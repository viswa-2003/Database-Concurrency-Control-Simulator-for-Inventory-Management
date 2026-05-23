#!/bin/bash

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Database configuration
DB_CONTAINER="inventory-concurrency-control-db-1"
DB_USER="user"
DB_NAME="inventory_db"
DB_PASSWORD="password"

# Monitor settings
REFRESH_INTERVAL=${1:-2}  # Default 2 seconds
MONITOR_DURATION=${2:-30}   # Default 30 seconds

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Database Lock Monitor${NC}"
echo -e "${BLUE}========================================${NC}"
echo -e "Container: $DB_CONTAINER"
echo -e "Database: $DB_NAME"
echo -e "Refresh interval: ${REFRESH_INTERVAL}s"
echo -e "Monitor duration: ${MONITOR_DURATION}s"
echo -e "${BLUE}========================================${NC}"
echo ""

# Function to check if container is running
check_container() {
    if ! docker ps --format "table {{.Names}}" | grep -q "$DB_CONTAINER"; then
        echo -e "${RED}Error: Database container '$DB_CONTAINER' is not running${NC}"
        echo -e "${YELLOW}Make sure to run 'docker-compose up -d' first${NC}"
        exit 1
    fi
}

# Function to execute SQL query
execute_sql() {
    local query=$1
    docker exec -e PGPASSWORD=$DB_PASSWORD $DB_CONTAINER psql -U $DB_USER -d $DB_NAME -t -c "$query" 2>/dev/null
}

# Function to get active locks
get_active_locks() {
    echo -e "${CYAN}=== Active Locks at $(date +'%Y-%m-%d %H:%M:%S') ===${NC}"
    
    local query="
    SELECT 
        COALESCE(locktype, 'N/A') as lock_type,
        COALESCE(relation::regclass::text, 'N/A') as table_name,
        COALESCE(mode, 'N/A') as lock_mode,
        COALESCE(granted::text, 'N/A') as granted,
        COALESCE(pid::text, 'N/A') as pid,
        COALESCE(application_name, 'N/A') as app_name,
        COALESCE(LEFT(query, 50), 'N/A') as query_preview
    FROM pg_locks
    LEFT JOIN pg_stat_activity ON pg_locks.pid = pg_stat_activity.pid
    WHERE NOT granted 
       OR locktype = 'transactionid'
       OR (locktype = 'relation' AND mode LIKE '%Row%Lock%')
    ORDER BY granted DESC, lock_type, table_name;
    "
    
    local result=$(execute_sql "$query")
    
    if [ -z "$result" ]; then
        echo -e "${GREEN}No active locks detected${NC}"
    else
        echo "$result" | while IFS='|' read -r lock_type table_name lock_mode granted pid app_name query_preview; do
            # Trim whitespace
            lock_type=$(echo "$lock_type" | xargs)
            table_name=$(echo "$table_name" | xargs)
            lock_mode=$(echo "$lock_mode" | xargs)
            granted=$(echo "$granted" | xargs)
            pid=$(echo "$pid" | xargs)
            app_name=$(echo "$app_name" | xargs)
            query_preview=$(echo "$query_preview" | xargs)
            
            # Color based on lock type and granted status
            if [[ "$granted" == "f" ]]; then
                echo -e "${RED}WAITING  | $lock_type | $table_name | $lock_mode | PID: $pid | $app_name${NC}"
            else
                echo -e "${GREEN}GRANTED  | $lock_type | $table_name | $lock_mode | PID: $pid | $app_name${NC}"
            fi
            if [ -n "$query_preview" ] && [ "$query_preview" != "N/A" ]; then
                echo -e "         Query: ${YELLOW}$query_preview...${NC}"
            fi
        done
    fi
    echo ""
}

# Function to get row-level locks
get_row_locks() {
    echo -e "${CYAN}=== Row-Level Locks (FOR UPDATE) ===${NC}"
    
    local query="
    SELECT 
        pid,
        relation::regclass::text as table_name,
        mode,
        granted
    FROM pg_locks
    WHERE locktype = 'relation' 
      AND mode IN ('RowShareLock', 'RowExclusiveLock', 'ShareRowExclusiveLock')
    ORDER BY granted DESC;
    "
    
    local result=$(execute_sql "$query")
    
    if [ -z "$result" ]; then
        echo -e "${GREEN}No row-level locks detected${NC}"
    else
        echo "$result" | while IFS='|' read -r pid table_name mode granted; do
            pid=$(echo "$pid" | xargs)
            table_name=$(echo "$table_name" | xargs)
            mode=$(echo "$mode" | xargs)
            granted=$(echo "$granted" | xargs)
            
            if [[ "$granted" == "t" ]]; then
                echo -e "${GREEN}✓ GRANTED | PID: $pid | Table: $table_name | Mode: $mode${NC}"
            else
                echo -e "${RED}⏳ WAITING | PID: $pid | Table: $table_name | Mode: $mode${NC}"
            fi
        done
    fi
    echo ""
}

# Function to get blocking queries
get_blocking_queries() {
    echo -e "${CYAN}=== Blocking Queries ===${NC}"
    
    local query="
    SELECT 
        blocked.pid AS blocked_pid,
        blocked.query AS blocked_query,
        blocking.pid AS blocking_pid,
        blocking.query AS blocking_query
    FROM pg_stat_activity blocked
    JOIN pg_locks blocked_locks ON blocked.pid = blocked_locks.pid
    JOIN pg_locks blocking_locks ON blocked_locks.locktype = blocking_locks.locktype
        AND blocked_locks.relation = blocking_locks.relation
        AND blocked_locks.page = blocking_locks.page
        AND blocked_locks.tuple = blocking_locks.tuple
        AND blocked_locks.virtualxid = blocking_locks.virtualxid
        AND blocked_locks.transactionid = blocking_locks.transactionid
        AND blocked_locks.classid = blocking_locks.classid
        AND blocked_locks.objid = blocking_locks.objid
        AND blocked_locks.objsubid = blocking_locks.objsubid
    JOIN pg_stat_activity blocking ON blocking.pid = blocking_locks.pid
    WHERE NOT blocked_locks.granted
        AND blocked.query NOT LIKE '%pg_stat_activity%';
    "
    
    local result=$(execute_sql "$query")
    
    if [ -z "$result" ]; then
        echo -e "${GREEN}No blocking queries detected${NC}"
    else
        echo "$result" | while IFS='|' read -r blocked_pid blocked_query blocking_pid blocking_query; do
            blocked_pid=$(echo "$blocked_pid" | xargs)
            blocked_query=$(echo "$blocked_query" | xargs)
            blocking_pid=$(echo "$blocking_pid" | xargs)
            blocking_query=$(echo "$blocking_query" | xargs)
            
            echo -e "${RED}Blocked PID: $blocked_pid${NC}"
            echo -e "  Query: ${YELLOW}$blocked_query${NC}"
            echo -e "${GREEN}Blocking PID: $blocking_pid${NC}"
            echo -e "  Query: ${YELLOW}$blocking_query${NC}"
            echo "---"
        done
    fi
    echo ""
}

# Function to get transaction information
get_transaction_info() {
    echo -e "${CYAN}=== Active Transactions ===${NC}"
    
    local query="
    SELECT 
        pid,
        usename as user,
        application_name,
        state,
        LEFT(query, 100) as query_preview,
        NOW() - query_start as duration
    FROM pg_stat_activity
    WHERE state != 'idle'
        AND query NOT LIKE '%pg_stat_activity%'
        AND query NOT LIKE '%information_schema%'
    ORDER BY query_start;
    "
    
    local result=$(execute_sql "$query")
    
    if [ -z "$result" ]; then
        echo -e "${GREEN}No active transactions${NC}"
    else
        echo "$result" | while IFS='|' read -r pid user app_name state query_preview duration; do
            pid=$(echo "$pid" | xargs)
            user=$(echo "$user" | xargs)
            app_name=$(echo "$app_name" | xargs)
            state=$(echo "$state" | xargs)
            query_preview=$(echo "$query_preview" | xargs)
            duration=$(echo "$duration" | xargs)
            
            if [[ "$state" == "active" ]]; then
                echo -e "${GREEN}PID: $pid | User: $user | App: $app_name | State: $state | Duration: $duration${NC}"
                echo -e "  Query: ${YELLOW}$query_preview...${NC}"
            else
                echo -e "${BLUE}PID: $pid | User: $user | App: $app_name | State: $state | Duration: $duration${NC}"
                echo -e "  Query: ${YELLOW}$query_preview...${NC}"
            fi
        done
    fi
    echo ""
}

# Function to get lock statistics summary
get_lock_stats() {
    echo -e "${CYAN}=== Lock Statistics Summary ===${NC}"
    
    local query="
    SELECT 
        locktype,
        COUNT(*) as total_locks,
        COUNT(CASE WHEN granted THEN 1 END) as granted_locks,
        COUNT(CASE WHEN NOT granted THEN 1 END) as waiting_locks
    FROM pg_locks
    WHERE locktype IN ('relation', 'transactionid', 'tuple')
    GROUP BY locktype
    ORDER BY locktype;
    "
    
    local result=$(execute_sql "$query")
    
    if [ -z "$result" ]; then
        echo -e "${GREEN}No lock statistics available${NC}"
    else
        echo "$result" | while IFS='|' read -r locktype total granted waiting; do
            locktype=$(echo "$locktype" | xargs)
            total=$(echo "$total" | xargs)
            granted=$(echo "$granted" | xargs)
            waiting=$(echo "$waiting" | xargs)
            
            echo -e "Lock Type: $locktype"
            echo -e "  Total Locks: $total"
            echo -e "  Granted: ${GREEN}$granted${NC}"
            echo -e "  Waiting: ${RED}$waiting${NC}"
        done
    fi
    echo ""
}

# Main monitoring loop
main() {
    check_container
    
    echo -e "${YELLOW}Starting lock monitor...${NC}"
    echo -e "${YELLOW}Press Ctrl+C to stop${NC}"
    echo ""
    
    END_TIME=$((SECONDS + MONITOR_DURATION))
    
    while [ $SECONDS -lt $END_TIME ]; do
        clear
        echo -e "${BLUE}════════════════════════════════════════════════════════════════════${NC}"
        echo -e "${BLUE}                    DATABASE LOCK MONITOR - $(date +'%H:%M:%S')${NC}"
        echo -e "${BLUE}════════════════════════════════════════════════════════════════════${NC}"
        echo ""
        
        get_lock_stats
        get_active_locks
        get_row_locks
        get_blocking_queries
        get_transaction_info
        
        echo -e "${YELLOW}Refreshing in ${REFRESH_INTERVAL}s... (${MONITOR_DURATION}s remaining)${NC}"
        sleep $REFRESH_INTERVAL
    done
    
    echo -e "${GREEN}Monitor completed after ${MONITOR_DURATION}s${NC}"
}

# Handle Ctrl+C gracefully
trap 'echo -e "\n${GREEN}Monitor stopped by user${NC}"; exit 0' INT

# Run main function
main
#!/bin/bash

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
API_URL="http://localhost:8080"
ENDPOINT=$1
PRODUCT_ID=1
QUANTITY=10
CONCURRENT_REQUESTS=20

# Global variables to store initial state
INITIAL_STOCK=0
INITIAL_VERSION=0

# Validate input
if [ -z "$ENDPOINT" ]; then
    echo -e "${RED}Usage: $0 <pessimistic|optimistic>${NC}"
    exit 1
fi

if [[ "$ENDPOINT" != "pessimistic" && "$ENDPOINT" != "optimistic" ]]; then
    echo -e "${RED}Error: Endpoint must be 'pessimistic' or 'optimistic'${NC}"
    exit 1
fi

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Concurrency Test - $ENDPOINT Locking${NC}"
echo -e "${BLUE}========================================${NC}"
echo -e "API URL: $API_URL"
echo -e "Product ID: $PRODUCT_ID"
echo -e "Quantity per request: $QUANTITY"
echo -e "Concurrent requests: $CONCURRENT_REQUESTS"
echo ""

# Function to check if API is healthy
check_api_health() {
    echo -e "${YELLOW}Checking API health...${NC}"
    for i in {1..10}; do
        if curl -s -f "$API_URL/health" > /dev/null 2>&1; then
            echo -e "${GREEN}API is healthy!${NC}"
            return 0
        fi
        echo -n "."
        sleep 1
    done
    echo -e "${RED}API is not responding. Please ensure the application is running.${NC}"
    exit 1
}

# Function to reset product state and capture initial stock
reset_and_capture_state() {
    echo -e "${YELLOW}Resetting product state...${NC}"
    RESPONSE=$(curl -s -X POST "$API_URL/api/products/reset")
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}Product state reset successfully${NC}"
        
        # Get and store initial state
        INITIAL_STATE=$(curl -s "$API_URL/api/products/$PRODUCT_ID")
        INITIAL_STOCK=$(echo "$INITIAL_STATE" | grep -o '"stock":[0-9]*' | head -1 | cut -d':' -f2)
        INITIAL_VERSION=$(echo "$INITIAL_STATE" | grep -o '"version":[0-9]*' | head -1 | cut -d':' -f2)
        
        echo -e "Initial product state: $INITIAL_STATE"
        echo -e "Captured initial stock: $INITIAL_STOCK"
        echo -e "Captured initial version: $INITIAL_VERSION"
    else
        echo -e "${RED}Failed to reset product state${NC}"
        exit 1
    fi
    echo ""
}

# Function to get initial stats
get_initial_stats() {
    echo -e "${YELLOW}Getting initial order statistics...${NC}"
    INITIAL_STATS=$(curl -s "$API_URL/api/orders/stats")
    echo -e "Initial stats: $INITIAL_STATS"
    echo ""
}

# Function to run concurrent requests
run_concurrent_requests() {
    echo -e "${YELLOW}Starting $CONCURRENT_REQUESTS concurrent $ENDPOINT requests...${NC}"
    echo ""
    
    # Create temporary directory for response logs
    TEMP_DIR=$(mktemp -d)
    
    # Array to store background job PIDs
    PIDS=()
    
    # Start timer
    START_TIME=$(date +%s)
    
    # Launch concurrent requests
    for i in $(seq 1 $CONCURRENT_REQUESTS); do
        USER_ID="test_user_${ENDPOINT}_${i}_$(date +%s%N)"
        REQUEST_BODY="{\"productId\": $PRODUCT_ID, \"quantity\": $QUANTITY, \"userId\": \"$USER_ID\"}"
        
        # Run request in background and save response
        curl -s -X POST \
            -H "Content-Type: application/json" \
            -d "$REQUEST_BODY" \
            "$API_URL/api/orders/$ENDPOINT" \
            > "$TEMP_DIR/response_$i.json" 2>&1 &
        
        PIDS+=($!)
        
        # Small delay to stagger requests slightly
        sleep 0.05
    done
    
    # Wait for all requests to complete
    echo -e "${YELLOW}Waiting for all requests to complete...${NC}"
    for pid in "${PIDS[@]}"; do
        wait $pid 2>/dev/null
    done
    
    # End timer
    END_TIME=$(date +%s)
    DURATION=$((END_TIME - START_TIME))
    
    echo -e "${GREEN}All requests completed in ${DURATION}s${NC}"
    echo ""
    
    # Analyze responses
    echo -e "${BLUE}=== Response Analysis ===${NC}"
    
    SUCCESS_COUNT=0
    FAILURE_COUNT=0
    CONFLICT_COUNT=0
    
    for i in $(seq 1 $CONCURRENT_REQUESTS); do
        RESPONSE_FILE="$TEMP_DIR/response_$i.json"
        if [ -f "$RESPONSE_FILE" ]; then
            if grep -q "orderId" "$RESPONSE_FILE"; then
                SUCCESS_COUNT=$((SUCCESS_COUNT + 1))
            elif grep -q "Insufficient stock" "$RESPONSE_FILE"; then
                FAILURE_COUNT=$((FAILURE_COUNT + 1))
            elif grep -q "concurrent modification" "$RESPONSE_FILE"; then
                CONFLICT_COUNT=$((CONFLICT_COUNT + 1))
            else
                FAILURE_COUNT=$((FAILURE_COUNT + 1))
            fi
        else
            FAILURE_COUNT=$((FAILURE_COUNT + 1))
        fi
    done
    
    echo -e "Successful orders: ${GREEN}$SUCCESS_COUNT${NC}"
    echo -e "Out of stock failures: ${YELLOW}$FAILURE_COUNT${NC}"
    echo -e "Concurrency conflicts: ${RED}$CONFLICT_COUNT${NC}"
    echo ""
    
    # Show sample successful response
    if [ $SUCCESS_COUNT -gt 0 ]; then
        echo -e "${BLUE}=== Sample Successful Response ===${NC}"
        for i in $(seq 1 $CONCURRENT_REQUESTS); do
            RESPONSE_FILE="$TEMP_DIR/response_$i.json"
            if [ -f "$RESPONSE_FILE" ] && grep -q "orderId" "$RESPONSE_FILE"; then
                cat "$RESPONSE_FILE" | python3 -m json.tool 2>/dev/null || cat "$RESPONSE_FILE"
                break
            fi
        done
        echo ""
    fi
    
    # Show sample failure response (if any)
    if [ $FAILURE_COUNT -gt 0 ]; then
        echo -e "${BLUE}=== Sample Failure Response ===${NC}"
        for i in $(seq 1 $CONCURRENT_REQUESTS); do
            RESPONSE_FILE="$TEMP_DIR/response_$i.json"
            if [ -f "$RESPONSE_FILE" ] && grep -q "Insufficient stock" "$RESPONSE_FILE"; then
                cat "$RESPONSE_FILE" | python3 -m json.tool 2>/dev/null || cat "$RESPONSE_FILE"
                break
            fi
        done
        echo ""
    fi
    
    # Show sample conflict response (if any)
    if [ $CONFLICT_COUNT -gt 0 ]; then
        echo -e "${BLUE}=== Sample Conflict Response ===${NC}"
        for i in $(seq 1 $CONCURRENT_REQUESTS); do
            RESPONSE_FILE="$TEMP_DIR/response_$i.json"
            if [ -f "$RESPONSE_FILE" ] && grep -q "concurrent modification" "$RESPONSE_FILE"; then
                cat "$RESPONSE_FILE" | python3 -m json.tool 2>/dev/null || cat "$RESPONSE_FILE"
                break
            fi
        done
        echo ""
    fi
    
    # Cleanup
    rm -rf "$TEMP_DIR"
    
    # Return success count via global variable
    SUCCESS_RESULT=$SUCCESS_COUNT
}

# Function to get final stats
get_final_stats() {
    echo -e "${BLUE}=== Final Order Statistics ===${NC}"
    FINAL_STATS=$(curl -s "$API_URL/api/orders/stats")
    echo "$FINAL_STATS" | python3 -m json.tool 2>/dev/null || echo "$FINAL_STATS"
    echo ""
    
    # Get final product state
    echo -e "${BLUE}=== Final Product State ===${NC}"
    FINAL_PRODUCT=$(curl -s "$API_URL/api/products/$PRODUCT_ID")
    echo "$FINAL_PRODUCT" | python3 -m json.tool 2>/dev/null || echo "$FINAL_PRODUCT"
    echo ""
}

# Function to calculate expected vs actual
calculate_expected_actual() {
    echo -e "${BLUE}=== Expected vs Actual Analysis ===${NC}"
    
    SUCCESS_COUNT=$1
    
    # Get actual final stock
    FINAL_RESPONSE=$(curl -s "$API_URL/api/products/$PRODUCT_ID")
    ACTUAL_STOCK=$(echo "$FINAL_RESPONSE" | grep -o '"stock":[0-9]*' | head -1 | cut -d':' -f2)
    ACTUAL_VERSION=$(echo "$FINAL_RESPONSE" | grep -o '"version":[0-9]*' | head -1 | cut -d':' -f2)
    
    if [ -n "$INITIAL_STOCK" ] && [ -n "$SUCCESS_COUNT" ] && [ -n "$ACTUAL_STOCK" ]; then
        EXPECTED_STOCK=$((INITIAL_STOCK - SUCCESS_COUNT * QUANTITY))
        
        echo -e "Initial stock: ${GREEN}$INITIAL_STOCK${NC}"
        echo -e "Initial version: ${GREEN}$INITIAL_VERSION${NC}"
        echo -e "Successful orders: ${GREEN}$SUCCESS_COUNT${NC}"
        echo -e "Quantity per order: ${GREEN}$QUANTITY${NC}"
        echo -e "Expected final stock: ${BLUE}$EXPECTED_STOCK${NC}"
        echo -e "Actual final stock: ${BLUE}$ACTUAL_STOCK${NC}"
        echo -e "Actual final version: ${BLUE}$ACTUAL_VERSION${NC}"
        echo ""
        
        if [ "$EXPECTED_STOCK" -eq "$ACTUAL_STOCK" ]; then
            echo -e "${GREEN}✓ Stock consistency check PASSED${NC}"
            echo -e "${GREEN}✓ No overselling detected${NC}"
            
            # Verify stock never went negative
            if [ $ACTUAL_STOCK -ge 0 ]; then
                echo -e "${GREEN}✓ Stock never negative${NC}"
            fi
        else
            echo -e "${RED}✗ Stock consistency check FAILED${NC}"
            echo -e "${RED}Difference: $((ACTUAL_STOCK - EXPECTED_STOCK)) units${NC}"
        fi
        
        # Additional validation for optimistic locking
        if [ "$ENDPOINT" == "optimistic" ]; then
            EXPECTED_VERSION=$((INITIAL_VERSION + SUCCESS_COUNT))
            if [ "$ACTUAL_VERSION" -eq "$EXPECTED_VERSION" ]; then
                echo -e "${GREEN}✓ Version tracking correct (incremented by $SUCCESS_COUNT)${NC}"
            else
                echo -e "${YELLOW}⚠ Version tracking: expected $EXPECTED_VERSION, got $ACTUAL_VERSION${NC}"
            fi
        fi
    else
        echo -e "${RED}Failed to retrieve or calculate values${NC}"
        echo -e "Initial stock: '$INITIAL_STOCK'"
        echo -e "Success count: '$SUCCESS_COUNT'"
        echo -e "Actual stock: '$ACTUAL_STOCK'"
    fi
    echo ""
}

# Main test execution
main() {
    # Check API health
    check_api_health
    
    # Reset product state and capture initial values
    reset_and_capture_state
    
    # Get initial stats
    get_initial_stats
    
    # Run concurrent requests
    run_concurrent_requests
    
    # Get success count from global variable
    SUCCESS_COUNT=$SUCCESS_RESULT
    
    # Get final stats
    get_final_stats
    
    # Calculate expected vs actual
    calculate_expected_actual "$SUCCESS_COUNT"
    
    echo -e "${BLUE}========================================${NC}"
    echo -e "${GREEN}Test completed for $ENDPOINT locking strategy${NC}"
    echo -e "${BLUE}========================================${NC}"
}

# Run main function
main
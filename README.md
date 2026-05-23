# Inventory Concurrency Control Simulator

A comprehensive REST API that demonstrates and compares pessimistic and optimistic locking strategies for inventory management in high-concurrency environments.

## Features

- **Pessimistic Locking**: Uses `SELECT FOR UPDATE` to acquire row-level locks
- **Optimistic Locking**: Implements version-based conflict detection with automatic retry mechanism
- **Comprehensive Testing**: Scripts for concurrency testing and lock monitoring
- **Docker Containerization**: Fully containerized with Docker Compose
- **Structured Logging**: Detailed logging for debugging and analysis
- **Health Checks**: Built-in health monitoring for all services

## Architecture

### Locking Strategies

#### Pessimistic Locking
- Assumes conflicts are likely
- Locks records immediately using `SELECT FOR UPDATE`
- Simpler to implement but reduces concurrency
- Better for high-contention scenarios

#### Optimistic Locking
- Assumes conflicts are rare
- Uses version numbers to detect conflicts
- Implements exponential backoff retry mechanism (3 attempts)
- Better for low-contention, high-throughput scenarios

## Prerequisites

- Docker and Docker Compose
- Python 3.11+ (for local development)
- curl (for testing)
- PostgreSQL client tools (optional, for monitoring)

## Quick Start

### Using Docker (Recommended)

1. Clone the repository:
```bash
git clone <repository-url>
cd inventory-concurrency-control
Create environment configuration:

bash

Copy

Download
cp .env.example .env
Build and run with Docker Compose:

bash

Copy

Download
docker-compose up --build
The API will be available at http://localhost:8080

Local Development
Create virtual environment:

bash

Copy

Download
python -m venv venv
source venv/bin/activate  # On Windows: venv\Scripts\activate
Install dependencies:

bash

Copy

Download
pip install -r requirements.txt
Set up PostgreSQL database and update .env with your credentials

Run the application:

bash

Copy

Download
python app.py
API Endpoints
Order Management
Method	Endpoint	Description
POST	/api/orders/pessimistic	Create order using pessimistic locking
POST	/api/orders/optimistic	Create order using optimistic locking
GET	/api/orders/{orderId}	Get order by ID
GET	/api/orders/stats	Get order statistics
Product Management
Method	Endpoint	Description
GET	/api/products/{id}	Get product details
POST	/api/products/reset	Reset all products to initial state
Health Check
Method	Endpoint	Description
GET	/health	Health check endpoint
Testing
Concurrency Testing
Run concurrent request tests:

bash

Copy

Download
# Make scripts executable
chmod +x concurrent-test.sh monitor-locks.sh

# Test pessimistic locking
./concurrent-test.sh pessimistic

# Test optimistic locking
./concurrent-test.sh optimistic
Lock Monitoring
Monitor database locks in real-time:

bash

Copy

Download
# Monitor with 2-second refresh for 30 seconds
./monitor-locks.sh 2 30
Example Requests
Pessimistic Locking Order
bash

Copy

Download
curl -X POST http://localhost:8080/api/orders/pessimistic \
  -H "Content-Type: application/json" \
  -d '{
    "productId": 1,
    "quantity": 10,
    "userId": "user123"
  }'
Response (201 Created):

json

Copy

Download
{
  "orderId": 1,
  "productId": 1,
  "quantityOrdered": 10,
  "stockRemaining": 90
}
Optimistic Locking Order
bash

Copy

Download
curl -X POST http://localhost:8080/api/orders/optimistic \
  -H "Content-Type: application/json" \
  -d '{
    "productId": 1,
    "quantity": 10,
    "userId": "user456"
  }'
Response (201 Created):

json

Copy

Download
{
  "orderId": 2,
  "productId": 1,
  "quantityOrdered": 10,
  "stockRemaining": 90,
  "newVersion": 2
}
Get Order Statistics
bash

Copy

Download
curl http://localhost:8080/api/orders/stats
Response (200 OK):

json

Copy

Download
{
  "totalOrders": 50,
  "successfulOrders": 10,
  "failedOutOfStock": 30,
  "failedConflict": 10
}
Database Schema
Products Table
Column	Type	Constraints
id	SERIAL	PRIMARY KEY
name	VARCHAR(255)	NOT NULL
stock	INTEGER	NOT NULL, CHECK (stock >= 0)
version	INTEGER	NOT NULL, DEFAULT 1
created_at	TIMESTAMP	DEFAULT CURRENT_TIMESTAMP
updated_at	TIMESTAMP	DEFAULT CURRENT_TIMESTAMP
Orders Table
Column	Type	Constraints
id	SERIAL	PRIMARY KEY
product_id	INTEGER	FOREIGN KEY
quantity_ordered	INTEGER	NOT NULL
user_id	VARCHAR(255)	NOT NULL
status	VARCHAR(50)	NOT NULL
error_message	TEXT	
created_at	TIMESTAMP	DEFAULT CURRENT_TIMESTAMP
Configuration
Environment variables (.env file):

bash

Copy

Download
# Database Configuration
DATABASE_URL=postgresql://user:password@db:5432/inventory_db

# Application Configuration
API_PORT=8080
APP_HOST=0.0.0.0

# Retry Configuration
MAX_RETRY_ATTEMPTS=3
BASE_RETRY_DELAY_MS=50

# Lock Timeout
LOCK_TIMEOUT_MS=5000

# Logging
LOG_LEVEL=INFO
Performance Considerations
Pessimistic Locking
Pros: Simple, guaranteed consistency

Cons: Reduced concurrency, potential deadlocks

Best for: High-contention scenarios, banking systems

Optimistic Locking
Pros: High concurrency, no deadlocks

Cons: Complex retry logic, potential wasted work

Best for: Low-contention scenarios, social media, reviews

Troubleshooting
Container won't start
bash

Copy

Download
# Check logs
docker-compose logs app
docker-compose logs db

# Rebuild containers
docker-compose down -v
docker-compose up --build
Database connection issues
bash

Copy

Download
# Verify database is healthy
docker-compose ps

# Connect directly to database
docker exec -it inventory-concurrency-control-db-1 psql -U user -d inventory_db
Lock monitoring not working
bash

Copy

Download
# Ensure container name is correct
docker ps

# Update DB_CONTAINER in monitor-locks.sh if needed
Testing Results
Run the concurrency test and analyze results:

bash

Copy

Download
# Expected output for successful implementation
./concurrent-test.sh pessimistic

# You should see:
# - Stock consistency check PASSED
# - No negative stock values
# - Proper lock acquisition

./concurrent-test.sh optimistic

# You should see:
# - Retry mechanism working
# - Version conflicts detected
# - Stock consistency maintained
License
MIT

Contributing
Fork the repository

Create feature branch

Commit changes

Push to branch

Create Pull Request

text

Copy

Download

## 11. API Tests (tests/test_api.py)

```python
import pytest
import httpx
import asyncio
from typing import Dict, Any

BASE_URL = "http://localhost:8080"

class TestInventoryAPI:
    
    @pytest.mark.asyncio
    async def test_health_check(self):
        async with httpx.AsyncClient() as client:
            response = await client.get(f"{BASE_URL}/health")
            assert response.status_code == 200
            assert response.json()["status"] == "healthy"
    
    @pytest.mark.asyncio
    async def test_get_product(self):
        async with httpx.AsyncClient() as client:
            response = await client.get(f"{BASE_URL}/api/products/1")
            assert response.status_code == 200
            data = response.json()
            assert "id" in data
            assert "name" in data
            assert "stock" in data
            assert "version" in data
    
    @pytest.mark.asyncio
    async def test_reset_products(self):
        async with httpx.AsyncClient() as client:
            response = await client.post(f"{BASE_URL}/api/products/reset")
            assert response.status_code == 200
            assert response.json()["message"] == "Product inventory reset successfully."
    
    @pytest.mark.asyncio
    async def test_pessimistic_order_success(self):
        async with httpx.AsyncClient() as client:
            # Reset first
            await client.post(f"{BASE_URL}/api/products/reset")
            
            # Place order
            order_data = {
                "productId": 1,
                "quantity": 10,
                "userId": "test_user_1"
            }
            response = await client.post(
                f"{BASE_URL}/api/orders/pessimistic",
                json=order_data
            )
            assert response.status_code == 201
            data = response.json()
            assert data["quantityOrdered"] == 10
            assert data["stockRemaining"] == 90
    
    @pytest.mark.asyncio
    async def test_pessimistic_order_insufficient_stock(self):
        async with httpx.AsyncClient() as client:
            # Reset first
            await client.post(f"{BASE_URL}/api/products/reset")
            
            # Place order with insufficient stock
            order_data = {
                "productId": 1,
                "quantity": 200,
                "userId": "test_user_2"
            }
            response = await client.post(
                f"{BASE_URL}/api/orders/pessimistic",
                json=order_data
            )
            assert response.status_code == 400
            assert "Insufficient stock" in response.json()["error"]
    
    @pytest.mark.asyncio
    async def test_optimistic_order_success(self):
        async with httpx.AsyncClient() as client:
            # Reset first
            await client.post(f"{BASE_URL}/api/products/reset")
            
            # Place order
            order_data = {
                "productId": 1,
                "quantity": 10,
                "userId": "test_user_3"
            }
            response = await client.post(
                f"{BASE_URL}/api/orders/optimistic",
                json=order_data
            )
            assert response.status_code == 201
            data = response.json()
            assert data["quantityOrdered"] == 10
            assert data["stockRemaining"] == 90
            assert data["newVersion"] == 2
    
    @pytest.mark.asyncio
    async def test_order_stats(self):
        async with httpx.AsyncClient() as client:
            response = await client.get(f"{BASE_URL}/api/orders/stats")
            assert response.status_code == 200
            data = response.json()
            assert "totalOrders" in data
            assert "successfulOrders" in data
            assert "failedOutOfStock" in data
            assert "failedConflict" in data
    
    @pytest.mark.asyncio
    async def test_concurrent_pessimistic_orders(self):
        async with httpx.AsyncClient() as client:
            # Reset product
            await client.post(f"{BASE_URL}/api/products/reset")
            
            # Get initial stock
            product = await client.get(f"{BASE_URL}/api/products/1")
            initial_stock = product.json()["stock"]
            
            # Send 15 concurrent requests for 10 units each (stock is 100)
            tasks = []
            for i in range(15):
                order_data = {
                    "productId": 1,
                    "quantity": 10,
                    "userId": f"concurrent_user_{i}"
                }
                tasks.append(client.post(
                    f"{BASE_URL}/api/orders/pessimistic",
                    json=order_data
                ))
            
            responses = await asyncio.gather(*tasks, return_exceptions=True)
            
            # Count successful orders
            success_count = sum(1 for r in responses if not isinstance(r, Exception) and r.status_code == 201)
            
            # Verify only 10 succeeded (100 stock / 10 per order = 10)
            assert success_count == 10
            
            # Verify final stock is 0
            final_product = await client.get(f"{BASE_URL}/api/products/1")
            assert final_product.json()["stock"] == 0

if __name__ == "__main__":
    pytest.main(["-v", __file__])
Installation and Running Instructions
Make scripts executable:

bash

Copy

Download
chmod +x concurrent-test.sh monitor-locks.sh
Build and run with Docker:

bash

Copy

Download
docker-compose up --build
Run tests (in another terminal):

bash

Copy

Download
# Wait for containers to be healthy
docker-compose ps

# Run API tests
python -m pytest tests/test_api.py -v

# Run concurrency tests
./concurrent-test.sh pessimistic
./concurrent-test.sh optimistic

# Monitor locks
./monitor-locks.sh
This complete implementation provides:

Fully functional REST API with both locking strategies

Proper transaction management with rollback on errors

Retry mechanism with exponential backoff for optimistic locking

Comprehensive testing scripts for concurrency validation

Real-time lock monitoring to visualize database locks

Docker containerization with health checks and proper dependencies

Structured logging for debugging and analysis

Error handling with appropriate HTTP status codes

Database seeding with initial test data

Complete documentation for setup and usage

The system correctly handles:

Concurrent inventory updates without overselling

Version conflicts with automatic retries

Lock timeouts and deadlock prevention

Stock consistency with database-level constraints
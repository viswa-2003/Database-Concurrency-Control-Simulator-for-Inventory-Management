import requests
import json

BASE_URL = "http://localhost:8080"

def test_api():
    print("Testing Inventory Concurrency Control API\n")
    
    # Test health
    response = requests.get(f"{BASE_URL}/health")
    print(f"Health Check: {response.status_code} - {response.json()}")
    
    # Get product
    response = requests.get(f"{BASE_URL}/api/products/1")
    print(f"Product 1: {response.json()}")
    
    # Reset products
    response = requests.post(f"{BASE_URL}/api/products/reset")
    print(f"Reset: {response.json()}")
    
    # Test pessimistic order
    order_data = {"productId": 1, "quantity": 10, "userId": "python_test_1"}
    response = requests.post(f"{BASE_URL}/api/orders/pessimistic", json=order_data)
    print(f"Pessimistic Order: {response.status_code} - {response.json() if response.status_code == 201 else response.text}")
    
    # Test optimistic order
    order_data = {"productId": 1, "quantity": 5, "userId": "python_test_2"}
    response = requests.post(f"{BASE_URL}/api/orders/optimistic", json=order_data)
    print(f"Optimistic Order: {response.status_code} - {response.json() if response.status_code == 201 else response.text}")
    
    # Get stats
    response = requests.get(f"{BASE_URL}/api/orders/stats")
    print(f"Order Stats: {response.json()}")

if __name__ == "__main__":
    test_api()
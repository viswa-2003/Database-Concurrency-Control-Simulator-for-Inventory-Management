#!/bin/bash

API_URL="http://localhost:8080"

echo "Testing Pessimistic Locking..."
curl -X POST $API_URL/api/products/reset

echo -e "\nStarting 20 concurrent requests..."
for i in {1..20}; do
    curl -X POST $API_URL/api/orders/pessimistic \
      -H "Content-Type: application/json" \
      -d "{\"productId\":1,\"quantity\":10,\"userId\":\"user$i\"}" &
done

wait

echo -e "\n\nFinal Results:"
curl $API_URL/api/products/1
echo ""
curl $API_URL/api/orders/stats
echo ""
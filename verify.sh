#!/bin/bash

echo "=========================================="
echo "COMPLETE VERIFICATION TEST"
echo "=========================================="

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

# Test 1: Health Check
echo -n "Test 1: Health Check... "
HEALTH=$(curl -s http://localhost:8080/health)
if echo "$HEALTH" | grep -q "healthy"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 2: Get Product
echo -n "Test 2: Get Product... "
PRODUCT=$(curl -s http://localhost:8080/api/products/1)
if echo "$PRODUCT" | grep -q '"id":1'; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 3: Reset Products
echo -n "Test 3: Reset Products... "
RESET=$(curl -s -X POST http://localhost:8080/api/products/reset)
if echo "$RESET" | grep -q "successfully"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 4: Pessimistic Order Success
echo -n "Test 4: Pessimistic Order (Success)... "
ORDER=$(curl -s -X POST http://localhost:8080/api/orders/pessimistic \
    -H "Content-Type: application/json" \
    -d '{"productId":1,"quantity":5,"userId":"test"}')
if echo "$ORDER" | grep -q "orderId"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 5: Pessimistic Order Insufficient Stock
echo -n "Test 5: Pessimistic Order (Insufficient Stock)... "
ORDER=$(curl -s -X POST http://localhost:8080/api/orders/pessimistic \
    -H "Content-Type: application/json" \
    -d '{"productId":1,"quantity":1000,"userId":"test"}')
if echo "$ORDER" | grep -q "Insufficient stock"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 6: Optimistic Order Success
echo -n "Test 6: Optimistic Order (Success)... "
ORDER=$(curl -s -X POST http://localhost:8080/api/orders/optimistic \
    -H "Content-Type: application/json" \
    -d '{"productId":1,"quantity":5,"userId":"test"}')
if echo "$ORDER" | grep -q "newVersion"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 7: Optimistic Order Insufficient Stock
echo -n "Test 7: Optimistic Order (Insufficient Stock)... "
ORDER=$(curl -s -X POST http://localhost:8080/api/orders/optimistic \
    -H "Content-Type: application/json" \
    -d '{"productId":1,"quantity":1000,"userId":"test"}')
if echo "$ORDER" | grep -q "Insufficient stock"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 8: Stats Endpoint
echo -n "Test 8: Stats Endpoint... "
STATS=$(curl -s http://localhost:8080/api/orders/stats)
if echo "$STATS" | grep -q "totalOrders"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 9: Order Details
echo -n "Test 9: Get Order Details... "
ORDER_DETAIL=$(curl -s http://localhost:8080/api/orders/1)
if echo "$ORDER_DETAIL" | grep -q "status"; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

# Test 10: Version Increment Check
echo -n "Test 10: Version Increment... "
curl -s -X POST http://localhost:8080/api/products/reset > /dev/null
V1=$(curl -s http://localhost:8080/api/products/1 | grep -o '"version":[0-9]*' | cut -d':' -f2)
curl -s -X POST http://localhost:8080/api/orders/optimistic \
    -H "Content-Type: application/json" \
    -d '{"productId":1,"quantity":1,"userId":"test"}' > /dev/null
V2=$(curl -s http://localhost:8080/api/products/1 | grep -o '"version":[0-9]*' | cut -d':' -f2)
if [ $((V2)) -eq $((V1 + 1)) ]; then
    echo -e "${GREEN}✓ PASS${NC}"
else
    echo -e "${RED}✗ FAIL${NC}"
fi

echo ""
echo "=========================================="
echo "VERIFICATION COMPLETE"
echo "=========================================="

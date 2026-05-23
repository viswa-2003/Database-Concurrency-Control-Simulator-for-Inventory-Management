import os
import asyncio
import logging
from contextlib import asynccontextmanager
from typing import Optional
from datetime import datetime

from fastapi import FastAPI, HTTPException, Depends, status
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import create_engine, text
from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession, async_sessionmaker
from sqlalchemy.orm import sessionmaker
from tenacity import retry, stop_after_attempt, wait_exponential, retry_if_exception_type
import asyncpg

# Configure basic logging
logging.basicConfig(
    level=getattr(logging, os.getenv("LOG_LEVEL", "INFO")),
    format='%(asctime)s - %(name)s - %(levelname)s - %(message)s'
)
logger = logging.getLogger(__name__)

# Environment variables
DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://user:password@db:5432/inventory_db")
# Remove sslmode from asyncpg URL as it's not supported
ASYNC_DATABASE_URL = DATABASE_URL.replace("postgresql://", "postgresql+asyncpg://").split("?")[0]
API_PORT = int(os.getenv("API_PORT", "8080"))
MAX_RETRY_ATTEMPTS = int(os.getenv("MAX_RETRY_ATTEMPTS", "3"))
BASE_RETRY_DELAY_MS = int(os.getenv("BASE_RETRY_DELAY_MS", "50"))
LOCK_TIMEOUT_MS = int(os.getenv("LOCK_TIMEOUT_MS", "5000"))

logger.info(f"Using database URL: {ASYNC_DATABASE_URL}")

# SQLAlchemy setup
engine = create_engine(DATABASE_URL.split("?")[0], pool_size=20, max_overflow=40)
async_engine = create_async_engine(ASYNC_DATABASE_URL, pool_size=20, max_overflow=40, echo=False)
AsyncSessionLocal = async_sessionmaker(async_engine, expire_on_commit=False)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

# Pydantic models
class OrderRequest(BaseModel):
    productId: int = Field(..., ge=1, description="Product ID")
    quantity: int = Field(..., ge=1, le=1000, description="Quantity to order")
    userId: str = Field(..., min_length=1, max_length=255, description="User ID")

    @field_validator('quantity')
    @classmethod
    def validate_quantity(cls, v):
        if v <= 0:
            raise ValueError('Quantity must be positive')
        return v

class OrderResponse(BaseModel):
    orderId: int
    productId: int
    quantityOrdered: int
    stockRemaining: int
    newVersion: Optional[int] = None

class ProductResponse(BaseModel):
    id: int
    name: str
    stock: int
    version: int

class StatsResponse(BaseModel):
    totalOrders: int
    successfulOrders: int
    failedOutOfStock: int
    failedConflict: int

# Database helper functions
async def get_db():
    async with AsyncSessionLocal() as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise
        finally:
            await session.close()

@asynccontextmanager
async def lifespan(app: FastAPI):
    # Startup
    logger.info(f"Starting application")
    await init_database()
    yield
    # Shutdown
    logger.info("Shutting down application")
    await async_engine.dispose()
    engine.dispose()

# Initialize FastAPI app
app = FastAPI(
    title="Inventory Concurrency Control Simulator",
    description="API for demonstrating pessimistic and optimistic locking strategies",
    version="1.0.0",
    lifespan=lifespan
)

async def init_database():
    """Initialize database connection and verify setup"""
    max_retries = 5
    retry_delay = 2
    
    for attempt in range(max_retries):
        try:
            async with async_engine.connect() as conn:
                # Test connection
                await conn.execute(text("SELECT 1"))
                logger.info("Database connection successful")
                
                # Verify tables exist
                result = await conn.execute(text(
                    "SELECT COUNT(*) FROM information_schema.tables WHERE table_name = 'products'"
                ))
                if result.scalar() == 0:
                    logger.error("Products table not found. Please run seeds/init.sql")
                    raise Exception("Database not properly initialized")
                else:
                    logger.info("Database tables verified")
                return
        except Exception as e:
            logger.error(f"Database initialization attempt {attempt + 1}/{max_retries} failed: {str(e)}")
            if attempt < max_retries - 1:
                logger.info(f"Retrying in {retry_delay} seconds...")
                await asyncio.sleep(retry_delay)
            else:
                logger.error("All database connection attempts failed")
                raise

# Helper functions
async def get_product_with_lock_pessimistic(db: AsyncSession, product_id: int):
    """Get product with pessimistic lock (FOR UPDATE)"""
    query = text("""
        SELECT id, name, stock, version 
        FROM products 
        WHERE id = :product_id 
        FOR UPDATE NOWAIT
    """)
    result = await db.execute(query, {"product_id": product_id})
    return result.first()

async def update_product_pessimistic(db: AsyncSession, product_id: int, new_stock: int):
    """Update product stock with pessimistic locking"""
    query = text("""
        UPDATE products 
        SET stock = :new_stock, updated_at = CURRENT_TIMESTAMP
        WHERE id = :product_id
        RETURNING stock, version
    """)
    result = await db.execute(query, {"product_id": product_id, "new_stock": new_stock})
    await db.flush()
    return result.first()

async def get_product_optimistic(db: AsyncSession, product_id: int):
    """Get product without lock for optimistic locking"""
    query = text("""
        SELECT id, name, stock, version 
        FROM products 
        WHERE id = :product_id
    """)
    result = await db.execute(query, {"product_id": product_id})
    return result.first()

async def update_product_optimistic(db: AsyncSession, product_id: int, new_stock: int, current_version: int):
    """Update product stock with version check for optimistic locking"""
    query = text("""
        UPDATE products 
        SET stock = :new_stock, version = version + 1, updated_at = CURRENT_TIMESTAMP
        WHERE id = :product_id AND version = :current_version
        RETURNING stock, version
    """)
    result = await db.execute(query, {
        "product_id": product_id, 
        "new_stock": new_stock,
        "current_version": current_version
    })
    await db.flush()
    return result.first()

async def create_order_record(db: AsyncSession, product_id: int, quantity: int, user_id: str, status: str, error_message: str = None):
    """Create an order record"""
    query = text("""
        INSERT INTO orders (product_id, quantity_ordered, user_id, status, error_message)
        VALUES (:product_id, :quantity, :user_id, :status, :error_message)
        RETURNING id
    """)
    result = await db.execute(query, {
        "product_id": product_id,
        "quantity": quantity,
        "user_id": user_id,
        "status": status,
        "error_message": error_message
    })
    await db.flush()
    return result.scalar()

# API Endpoints

@app.get("/health", status_code=status.HTTP_200_OK)
async def health_check():
    """Health check endpoint"""
    return {"status": "healthy", "timestamp": datetime.now().isoformat()}

@app.post("/api/orders/pessimistic", response_model=OrderResponse, status_code=status.HTTP_201_CREATED)
async def create_order_pessimistic(request: OrderRequest, db: AsyncSession = Depends(get_db)):
    """
    Create an order using pessimistic locking (SELECT FOR UPDATE)
    """
    logger.info(f"Processing pessimistic order - product_id: {request.productId}, quantity: {request.quantity}, user_id: {request.userId}")
    
    try:
        # Start transaction with lock timeout
        await db.execute(text(f"SET LOCAL lock_timeout = '{LOCK_TIMEOUT_MS}ms'"))
        
        # Get product with pessimistic lock
        product = await get_product_with_lock_pessimistic(db, request.productId)
        
        if not product:
            logger.warning(f"Product not found: {request.productId}")
            await create_order_record(
                db, request.productId, request.quantity, request.userId, 
                "FAILED_OUT_OF_STOCK", "Product not found"
            )
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")
        
        # Check stock availability
        if product.stock < request.quantity:
            logger.warning(f"Insufficient stock for product {request.productId} - available: {product.stock}, requested: {request.quantity}")
            await create_order_record(
                db, request.productId, request.quantity, request.userId,
                "FAILED_OUT_OF_STOCK", f"Insufficient stock. Available: {product.stock}"
            )
            raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Insufficient stock")
        
        # Update stock
        new_stock = product.stock - request.quantity
        updated_product = await update_product_pessimistic(db, request.productId, new_stock)
        
        # Create success order record
        order_id = await create_order_record(
            db, request.productId, request.quantity, request.userId,
            "SUCCESS"
        )
        
        logger.info(f"Pessimistic order successful - order_id: {order_id}, new_stock: {new_stock}")
        
        return OrderResponse(
            orderId=order_id,
            productId=request.productId,
            quantityOrdered=request.quantity,
            stockRemaining=new_stock
        )
        
    except asyncpg.exceptions.LockNotAvailableError:
        logger.error(f"Lock timeout in pessimistic order for product {request.productId}")
        await create_order_record(
            db, request.productId, request.quantity, request.userId,
            "FAILED_CONFLICT", "Lock acquisition timeout"
        )
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="Unable to acquire lock. System is busy. Please try again."
        )
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Unexpected error in pessimistic order: {str(e)}")
        await create_order_record(
            db, request.productId, request.quantity, request.userId,
            "FAILED_CONFLICT", str(e)
        )
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail=f"Internal server error: {str(e)}")

@app.post("/api/orders/optimistic", response_model=OrderResponse, status_code=status.HTTP_201_CREATED)
async def create_order_optimistic(request: OrderRequest, db: AsyncSession = Depends(get_db)):
    """
    Create an order using optimistic locking with retry mechanism
    """
    logger.info(f"Processing optimistic order - product_id: {request.productId}, quantity: {request.quantity}, user_id: {request.userId}")
    
    @retry(
        stop=stop_after_attempt(MAX_RETRY_ATTEMPTS),
        wait=wait_exponential(multiplier=BASE_RETRY_DELAY_MS/1000, min=0.05, max=0.5),
        retry=retry_if_exception_type(HTTPException),
        reraise=True
    )
    async def attempt_order(attempt: int = 1):
        logger.info(f"Optimistic order attempt {attempt} for product {request.productId}")
        
        try:
            # Start a new savepoint for this attempt
            await db.execute(text("SAVEPOINT attempt_sp"))
            
            # Get current product state (no lock)
            product = await get_product_optimistic(db, request.productId)
            
            if not product:
                await db.execute(text("ROLLBACK TO SAVEPOINT attempt_sp"))
                await create_order_record(
                    db, request.productId, request.quantity, request.userId,
                    "FAILED_OUT_OF_STOCK", "Product not found"
                )
                raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")
            
            # Check stock availability
            if product.stock < request.quantity:
                await db.execute(text("ROLLBACK TO SAVEPOINT attempt_sp"))
                await create_order_record(
                    db, request.productId, request.quantity, request.userId,
                    "FAILED_OUT_OF_STOCK", f"Insufficient stock. Available: {product.stock}"
                )
                raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Insufficient stock")
            
            # Try to update with version check
            new_stock = product.stock - request.quantity
            updated_product = await update_product_optimistic(
                db, request.productId, new_stock, product.version
            )
            
            if updated_product is None:
                # Version conflict detected
                await db.execute(text("ROLLBACK TO SAVEPOINT attempt_sp"))
                logger.warning(f"Version conflict in optimistic order attempt {attempt} - product_id: {request.productId}, version: {product.version}")
                
                # Only fail with conflict if all retries exhausted
                if attempt >= MAX_RETRY_ATTEMPTS:
                    await create_order_record(
                        db, request.productId, request.quantity, request.userId,
                        "FAILED_CONFLICT", f"Version conflict after {MAX_RETRY_ATTEMPTS} attempts"
                    )
                    raise HTTPException(
                        status_code=status.HTTP_409_CONFLICT,
                        detail="Failed to place order due to concurrent modification. Please try again."
                    )
                else:
                    # Retry the whole transaction
                    await db.execute(text("ROLLBACK TO SAVEPOINT attempt_sp"))
                    raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Retry transaction")
            
            # Success - create order record
            order_id = await create_order_record(
                db, request.productId, request.quantity, request.userId,
                "SUCCESS"
            )
            
            await db.execute(text("RELEASE SAVEPOINT attempt_sp"))
            
            logger.info(f"Optimistic order successful on attempt {attempt} - order_id: {order_id}, new_stock: {new_stock}, new_version: {updated_product.version}")
            
            return OrderResponse(
                orderId=order_id,
                productId=request.productId,
                quantityOrdered=request.quantity,
                stockRemaining=new_stock,
                newVersion=updated_product.version
            )
            
        except HTTPException as e:
            # Let retry mechanism handle 409 conflicts
            if e.status_code == status.HTTP_409_CONFLICT and attempt < MAX_RETRY_ATTEMPTS:
                raise  # This will trigger retry
            elif e.status_code == status.HTTP_409_CONFLICT:
                # All retries exhausted
                raise
            # For other HTTP exceptions, don't retry
            raise
        except Exception as e:
            logger.error(f"Unexpected error in optimistic order attempt {attempt}: {str(e)}")
            await db.execute(text("ROLLBACK TO SAVEPOINT attempt_sp"))
            raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail=f"Internal server error: {str(e)}")
    
    try:
        result = await attempt_order()
        return result
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Optimistic order failed after all retries: {str(e)}")
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to process order")

@app.get("/api/products/{product_id}", response_model=ProductResponse)
async def get_product(product_id: int, db: AsyncSession = Depends(get_db)):
    """Get product by ID"""
    query = text("SELECT id, name, stock, version FROM products WHERE id = :product_id")
    result = await db.execute(query, {"product_id": product_id})
    product = result.first()
    
    if not product:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Product not found")
    
    return ProductResponse(
        id=product.id,
        name=product.name,
        stock=product.stock,
        version=product.version
    )

@app.post("/api/products/reset", status_code=status.HTTP_200_OK)
async def reset_products(db: AsyncSession = Depends(get_db)):
    """Reset all products to initial state"""
    try:
        # Reset products to initial values
        query = text("""
            UPDATE products 
            SET stock = CASE 
                WHEN name = 'Super Widget' THEN 100
                WHEN name = 'Mega Gadget' THEN 50
                WHEN name = 'Ultra Device' THEN 75
                WHEN name = 'Pro Component' THEN 30
                ELSE 100
            END,
            version = 1,
            updated_at = CURRENT_TIMESTAMP
        """)
        await db.execute(query)
        await db.commit()
        
        logger.info("Products reset to initial state")
        return {"message": "Product inventory reset successfully."}
    except Exception as e:
        logger.error(f"Failed to reset products: {str(e)}")
        raise HTTPException(status_code=status.HTTP_500_INTERNAL_SERVER_ERROR, detail="Failed to reset products")

@app.get("/api/orders/stats", response_model=StatsResponse)
async def get_order_stats(db: AsyncSession = Depends(get_db)):
    """Get order statistics"""
    query = text("""
        SELECT 
            COUNT(*) as total_orders,
            COUNT(CASE WHEN status = 'SUCCESS' THEN 1 END) as successful_orders,
            COUNT(CASE WHEN status = 'FAILED_OUT_OF_STOCK' THEN 1 END) as failed_out_of_stock,
            COUNT(CASE WHEN status = 'FAILED_CONFLICT' THEN 1 END) as failed_conflict
        FROM orders
    """)
    result = await db.execute(query)
    stats = result.first()
    
    return StatsResponse(
        totalOrders=stats.total_orders or 0,
        successfulOrders=stats.successful_orders or 0,
        failedOutOfStock=stats.failed_out_of_stock or 0,
        failedConflict=stats.failed_conflict or 0
    )

@app.get("/api/orders/{order_id}")
async def get_order(order_id: int, db: AsyncSession = Depends(get_db)):
    """Get order by ID"""
    query = text("""
        SELECT id, product_id, quantity_ordered, user_id, status, error_message, created_at
        FROM orders 
        WHERE id = :order_id
    """)
    result = await db.execute(query, {"order_id": order_id})
    order = result.first()
    
    if not order:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Order not found")
    
    return {
        "id": order.id,
        "productId": order.product_id,
        "quantityOrdered": order.quantity_ordered,
        "userId": order.user_id,
        "status": order.status,
        "errorMessage": order.error_message,
        "createdAt": order.created_at.isoformat() if order.created_at else None
    }

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(
        "app:app",
        host=os.getenv("APP_HOST", "0.0.0.0"),
        port=API_PORT,
        reload=True,
        log_level=os.getenv("LOG_LEVEL", "info").lower()
    )
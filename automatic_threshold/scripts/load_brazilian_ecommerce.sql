\set ON_ERROR_STOP on

CREATE TABLE IF NOT EXISTS olist_customers (
    customer_id VARCHAR(50) PRIMARY KEY,
    customer_unique_id VARCHAR(50),
    customer_zip_code_prefix VARCHAR(10),
    customer_city VARCHAR(100),
    customer_state CHAR(2)
);

CREATE TABLE IF NOT EXISTS olist_geolocation (
    geolocation_zip_code_prefix VARCHAR(10),
    geolocation_lat DOUBLE PRECISION,
    geolocation_lng DOUBLE PRECISION,
    geolocation_city VARCHAR(100),
    geolocation_state CHAR(2)
);

CREATE TABLE IF NOT EXISTS olist_order_items (
    order_id VARCHAR(50),
    order_item_id INT,
    product_id VARCHAR(50),
    seller_id VARCHAR(50),
    shipping_limit_date TIMESTAMP,
    price NUMERIC(10,2),
    freight_value NUMERIC(10,2)
);

CREATE TABLE IF NOT EXISTS olist_order_payments (
    order_id VARCHAR(50),
    payment_sequential INT,
    payment_type VARCHAR(30),
    payment_installments INT,
    payment_value NUMERIC(10,2)
);

CREATE TABLE IF NOT EXISTS olist_order_reviews (
    review_id VARCHAR(50),
    order_id VARCHAR(50),
    review_score INT,
    review_comment_title TEXT,
    review_comment_message TEXT,
    review_creation_date TIMESTAMP,
    review_answer_timestamp TIMESTAMP
);

CREATE TABLE IF NOT EXISTS olist_orders (
    order_id VARCHAR(50) PRIMARY KEY,
    customer_id VARCHAR(50),
    order_status VARCHAR(20),
    order_purchase_timestamp TIMESTAMP,
    order_approved_at TIMESTAMP,
    order_delivered_carrier_date TIMESTAMP,
    order_delivered_customer_date TIMESTAMP,
    order_estimated_delivery_date TIMESTAMP
);

CREATE TABLE IF NOT EXISTS olist_products (
    product_id VARCHAR(50) PRIMARY KEY,
    product_category_name VARCHAR(100),
    product_name_lenght INT,
    product_description_lenght INT,
    product_photos_qty INT,
    product_weight_g INT,
    product_length_cm INT,
    product_height_cm INT,
    product_width_cm INT
);

CREATE TABLE IF NOT EXISTS olist_sellers (
    seller_id VARCHAR(50) PRIMARY KEY,
    seller_zip_code_prefix VARCHAR(10),
    seller_city VARCHAR(100),
    seller_state CHAR(2)
);

CREATE TABLE IF NOT EXISTS product_category_name_translation (
    product_category_name VARCHAR(100),
    product_category_name_english VARCHAR(100)
);

TRUNCATE TABLE
    olist_customers,
    olist_geolocation,
    olist_order_items,
    olist_order_payments,
    olist_order_reviews,
    olist_orders,
    olist_products,
    olist_sellers,
    product_category_name_translation;

\copy olist_customers FROM '__CUSTOMERS_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_geolocation FROM '__GEOLOCATION_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_order_items FROM '__ORDER_ITEMS_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_order_payments FROM '__ORDER_PAYMENTS_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_order_reviews FROM '__ORDER_REVIEWS_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_orders FROM '__ORDERS_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_products FROM '__PRODUCTS_FILE__' WITH (FORMAT csv, HEADER true)
\copy olist_sellers FROM '__SELLERS_FILE__' WITH (FORMAT csv, HEADER true)
\copy product_category_name_translation FROM '__TRANSLATION_FILE__' WITH (FORMAT csv, HEADER true)

ANALYZE olist_customers;
ANALYZE olist_geolocation;
ANALYZE olist_order_items;
ANALYZE olist_order_payments;
ANALYZE olist_order_reviews;
ANALYZE olist_orders;
ANALYZE olist_products;
ANALYZE olist_sellers;
ANALYZE product_category_name_translation;

DROP VIEW IF EXISTS olist_load_summary;

CREATE VIEW olist_load_summary AS
SELECT 'olist_customers' AS table_name, COUNT(*)::bigint AS row_count FROM olist_customers
UNION ALL
SELECT 'olist_geolocation', COUNT(*)::bigint FROM olist_geolocation
UNION ALL
SELECT 'olist_order_items', COUNT(*)::bigint FROM olist_order_items
UNION ALL
SELECT 'olist_order_payments', COUNT(*)::bigint FROM olist_order_payments
UNION ALL
SELECT 'olist_order_reviews', COUNT(*)::bigint FROM olist_order_reviews
UNION ALL
SELECT 'olist_orders', COUNT(*)::bigint FROM olist_orders
UNION ALL
SELECT 'olist_products', COUNT(*)::bigint FROM olist_products
UNION ALL
SELECT 'olist_sellers', COUNT(*)::bigint FROM olist_sellers
UNION ALL
SELECT 'product_category_name_translation', COUNT(*)::bigint FROM product_category_name_translation;

SELECT table_name, row_count
FROM olist_load_summary
ORDER BY table_name;

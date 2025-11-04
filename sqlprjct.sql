-- ------------------------------------CHANGE OVER TIME ANALYSIS------------------------------------
SELECT order_date ,SUM(sales_amount) FROM gold.fact_sales
GROUP BY order_date
ORDER BY order_date;

-- change over year
SELECT EXTRACT(YEAR FROM order_date) as order_year,SUM(sales_amount) as total_amount FROM gold.fact_sales
GROUP BY order_year
ORDER BY order_year;

-- change over month
SELECT EXTRACT(MONTH FROM order_date) as order_month, SUM(sales_amount) as total_amount FROM gold.fact_sales
GROUP BY order_month
ORDER BY order_month;

SELECT 
    DATE_TRUNC('month', order_date)::date AS month_start,
    SUM(sales_amount) AS total_amount
FROM gold.fact_sales
WHERE order_date IS NOT NULL
GROUP BY DATE_TRUNC('month', order_date)::date
ORDER BY month_start;

SELECT 
    TO_CHAR(DATE_TRUNC('month', order_date), 'YYYY-MM') AS month_year,
    SUM(sales_amount) AS total_amount
FROM gold.fact_sales
WHERE order_date IS NOT NULL
GROUP BY TO_CHAR(DATE_TRUNC('month', order_date), 'YYYY-MM')
ORDER BY month_year;

-- CUMULATIVE ANALYSIS(aggre gating the data progresively over the time)
-- Q:calculate total sales per month and running total of sales over the time!
SELECT
order_month,
total_amount,
SUM(total_amount) OVER(PARTITION By order_month ORDER BY order_month) AS running_total FROM
(
SELECT TO_CHAR(DATE_TRUNC('month',order_date),'YYYY-MM') AS order_month, SUM(sales_amount) as total_amount FROM gold.fact_sales
GROUP BY order_month
ORDER BY order_month
);

SELECT
order_month,
total_amount,
SUM(total_amount) OVER( ORDER BY order_month) AS running_total FROM
(
SELECT TO_CHAR(DATE_TRUNC('year',order_date),'YYYY-MM') AS order_month, SUM(sales_amount) as total_amount FROM gold.fact_sales
GROUP BY order_month
ORDER BY order_month
);

-- ------------------------------------PERFORMANCE ANALYSIS------------------------------------
-- analyze the yearly performance of product by comparing their sales by 
-- average sales performance
-- previouse sales performance
with yearly_product_sales AS(
SELECT EXTRACT(YEAR FROM f.order_date) AS order_year,
d.product_name AS product_name,
SUM(f.sales_amount) AS sales
FROM gold.fact_sales f LEFT JOIN gold.dim_products d ON f.product_key=d.product_key
GROUP BY EXTRACT(YEAR FROM f.order_date),product_name
)

SELECT order_year,
product_name,
sales,
ROUND(AVG(sales) OVER (PARTITION BY product_name)) as avg_sales,
sales - ROUND(AVG(sales) OVER (PARTITION BY product_name)) as diff,
CASE WHEN sales-ROUND(AVG(sales) OVER (PARTITION BY product_name))<0 THEN 'Below Avg'
 	 WHEN sales-ROUND(AVG(sales) OVER (PARTITION BY product_name))>0 THEN 'Above Abg'
	 ELSE 'Avg'
END "avg change",
LAG(sales) OVER (PARTITION BY product_name ORDER BY order_year) AS py_sales,
sales-LAG(sales) OVER (PARTITION BY product_name ORDER BY order_year) AS py_diff,
CASE WHEN sales-LAG(sales) OVER (PARTITION BY product_name ORDER BY order_year) < 0 THEN 'Sales Decrease'
 	 WHEN sales-LAG(sales) OVER (PARTITION BY product_name ORDER BY order_year) > 0 THEN 'Sales Increase'
	  ELSE 'No Change'
	  END "Sales Summary"

FROM yearly_product_sales WHERE order_year IS NOT NULL
ORDER BY product_name,order_year;

-- ------------------------------------ADVANCE ANALYTICS ------------------------------------
-- part to whole analysis
-- which category contributes the most to overall sales?
with categorical_sales AS(
SELECT 
category,
SUM(sales_amount) As sales
FROM gold.fact_sales f LEFT JOIN gold.dim_products p ON p.product_key=f.product_key
Group by category
)
SELECT category,
sales ,
SUM(sales) OVER() AS Total_sales,
CONCAT(ROUND(sales/SUM(sales) OVER()*100  ,2),'%') AS sales_percentage
FROM categorical_sales;

 -- ------------------------------------DAta SEGMENTATION ------------------------------------
-- segment product into cost ranges and count how many products fall into each segment
WITH product_segment AS(
SELECT product_key,product_name,cost,
CASE WHEN cost<100 THEN 'below 100'
	 WHEN cost BETWEEN 100 AND 500 THEN'100-500'
	 WHEN cost BETWEEN 500 AND 1000 THEN '500-1000'
	 ELSE 'ABOVE 1000'
	 END "cost_range"
FROM gold.dim_products
)
SELECT 
COUNT(product_key) AS total_products,
cost_range
FROM product_segment
GROUP BY cost_range 
ORDER BY total_products DESC;

-- group the customers into three segments according to their spendings (VIP,NEW,REGULAR)
-- VIP-at least 12 months of  history and total spending of more then 5000
-- REGULAR- at least 12 yeats of history and total spending of more 500 or less
-- N							``	EWLY- customers whos life span is less then 12 months

SELECT * FROM gold.fact_sales;
SELECT * FROM gold.dim_products;
SELECT * FROM gold.dim_customers;

with customer_life_span AS(
SELECT c.customer_key AS customer,
SUM(sales_amount) AS total_spending,
MIN(f.order_date) AS first_order,
MAX(f.order_date)AS last_order,
EXTRACT(YEAR FROM AGE(MAX(order_date), MIN(order_date))) * 12 +
EXTRACT(MONTH FROM AGE(MAX(order_date), MIN(order_date))) AS life_span
FROM gold.fact_sales f LEFT JOIN gold.dim_customers c ON f.customer_key = c.customer_key
GROUP BY customer
)

SELECT customer, total_spending, life_span,
CASE WHEN life_span>12 AND total_spending>5000 THEN 'VIP'
	 WHEN life_span>12 AND total_spending<5000 THEN 'REGULAR'
	 WHEN life_span<12 THEN 'NEW'
	 END "customer_category"
FROM customer_life_span 
ORDER BY customer;



---------------------------------------building customer report---------------------------------------
/*
===============================================================================
Customer Report
===============================================================================
Purpose:
    - This report consolidates key customer metrics and behaviors

Highlights:
	2. Segments customers into categories (VIP, Regular, New) and age groups.
    3. Aggregates customer-level metrics:
	   - total orders
	   - total sales
	   - total quantity purchased
	   - total products
	   - lifespan (in months)
    4. Calculates valuable KPIs:
	    - recency (months since last order)
		- average order value
		- average monthly spend
===============================================================================
*/

-- =============================================================================
-- Create Report: gold.report_customers
-- =============================================================================

-- 1. Gathers essential fields such as names, ages, and transaction details.
DROP VIEW IF EXISTS gold.report_customers;

CREATE VIEW gold.report_customers AS

WITH base_query AS(
SELECT
f.order_number,
f.product_key,
f.order_date,
f.sales_amount,
f.quantity,
c.customer_key AS customer_key,
c.customer_number AS customer_number,
CONCAT(c.first_name, ' ', c.last_name) AS customer_name,
EXTRACT(YEAR FROM AGE(CURRENT_DATE, c.birthdate))::int AS age
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c
ON c.customer_key = f.customer_key
WHERE order_date IS NOT NULL)
,customers_agregation AS(

-- 2. Segments customers into categories (VIP, Regular, New) and age groups.
-- 3. Aggregates customer-level metrics:
	   -- - total orders
	   -- - total sales
	   -- - total quantity purchased
	   -- - total products
	   -- - lifespan (in months)
SELECT customer_number,
	   customer_key,
	   customer_name,
	   age,
	   COUNT(DISTINCT order_number) AS total_order,
	   SUM(sales_amount) AS total_sales,
	   SUM(quantity) AS total_quantities,
	   COUNT(DISTINCT product_key) AS total_products,
	   MAX(order_date) AS latest_order,
	   MIN(order_date) AS oldest_order,
	   EXTRACT(YEAR FROM AGE(MAX(order_date), MIN(order_date))) * 12 +
	   EXTRACT(MONTH FROM AGE(MAX(order_date), MIN(order_date))) AS life_span,
	   CASE 
	        WHEN EXTRACT(YEAR FROM AGE(MAX(order_date), MIN(order_date))) * 12 +EXTRACT(MONTH FROM AGE(MAX(order_date), MIN(order_date)))>=12 AND SUM(sales_amount)>5000 THEN 'VIP'
	        WHEN EXTRACT(YEAR FROM AGE(MAX(order_date), MIN(order_date))) * 12 +EXTRACT(MONTH FROM AGE(MAX(order_date), MIN(order_date)))>=12 AND SUM(sales_amount)<5000 THEN 'REGULAR'
	        WHEN EXTRACT(YEAR FROM AGE(MAX(order_date), MIN(order_date))) * 12 +EXTRACT(MONTH FROM AGE(MAX(order_date), MIN(order_date)))<12 THEN 'NEW'
	   END "customer_category"
	   FROM base_query 
	   GROUP BY customer_number,
	   customer_key,
	   customer_name,
	   age)
-- 4. Calculates valuable KPIs:
-- - recency (months since last order)
-- -average order value
-- - average monthly spend
SELECT customer_number,
customer_key,
customer_name,
age,
total_order,
total_sales,
total_quantities,
total_products,
life_span,
customer_category,
-- calculate avg order value
CASE WHEN total_sales = 0 THEN 0
ELSE total_sales/total_order END "avg_order_sales",
-- calculate average monthly spend
CASE WHEN life_span=0 THEN 0
ELSE total_sales/life_span END "average monthly spend"

from customers_agregation;
SELECT * FROM gold.report_customers;



/*
===============================================================================
Product Report
===============================================================================
Purpose:
    - This report consolidates key product metrics and behaviors.

Highlights:
    1. Gathers essential fields such as product name, category, subcategory, and cost.
    2. Segments products by revenue to identify High-Performers, Mid-Range, or Low-Performers.
    3. Aggregates product-level metrics:
       - total orders
       - total sales
       - total quantity sold
       - total customers (unique)
       - lifespan (in months)
    4. Calculates valuable KPIs:
       - recency (months since last sale)
       - average order revenue (AOR)
       - average monthly revenue
===============================================================================
*/
-- =============================================================================
-- Create Report: gold.report_products
-- =============================================================================
DROP VIEW IF EXISTS gold.report_products;
CREATE VIEW gold.report_products AS

WITH base_query AS (
/*---------------------------------------------------------------------------
1) Base Query: Retrieves core columns from fact_sales and dim_products
---------------------------------------------------------------------------*/
    SELECT
	    f.order_number,
        f.order_date,
		f.customer_key,
        f.sales_amount,
        f.quantity,
        p.product_key,
        p.product_name,
        p.category,
        p.subcategory,
        p.cost
    FROM gold.fact_sales f
    LEFT JOIN gold.dim_products p
        ON f.product_key = p.product_key
    WHERE order_date IS NOT NULL  -- only consider valid sales dates
),

product_aggregations AS (
/*---------------------------------------------------------------------------
2) Product Aggregations: Summarizes key metrics at the product level
---------------------------------------------------------------------------*/
SELECT
    product_key,
    product_name,
    category,
    subcategory,
    cost,
    -- DATEDIFF(MONTH, MIN(order_date), MAX(order_date)) AS lifespan,
	EXTRACT(MONTH FROM AGE(MIN(order_date),MAX(order_date))) AS lifespan,
    MAX(order_date) AS last_sale_date,
    COUNT(DISTINCT order_number) AS total_orders,
	COUNT(DISTINCT customer_key) AS total_customers,
    SUM(sales_amount) AS total_sales,
    SUM(quantity) AS total_quantity,
	ROUND(AVG(sales_amount::numeric / NULLIF(quantity, 0)), 1) AS avg_selling_price
FROM base_query

GROUP BY
    product_key,
    product_name,
    category,
    subcategory,
    cost
)

/*---------------------------------------------------------------------------
  3) Final Query: Combines all product results into one output
---------------------------------------------------------------------------*/
SELECT 
	product_key,
	product_name,
	category,
	subcategory,
	cost,
	last_sale_date,
	-- DATEDIFF(MONTH, last_sale_date, GETDATE()) AS recency_in_months,
	 EXTRACT (MONTH FROM AGE(last_sale_date,CURRENT_DATE)) AS recency_in_months,
	CASE
		WHEN total_sales > 50000 THEN 'High-Performer'
		WHEN total_sales >= 10000 THEN 'Mid-Range'
		ELSE 'Low-Performer'
	END AS product_segment,
	lifespan,
	total_orders,
	total_sales,
	total_quantity,
	total_customers,
	avg_selling_price,
	-- Average Order Revenue (AOR)
	CASE 
		WHEN total_orders = 0 THEN 0
		ELSE total_sales / total_orders
	END AS avg_order_revenue,

	-- Average Monthly Revenue
	CASE
		WHEN lifespan = 0 THEN total_sales
		ELSE total_sales / lifespan
	END AS avg_monthly_revenue

FROM product_aggregations ;

SELECT * FROM gold.report_products
-- =============================================================================
-- 02_semantic_sql_vs_sql.sql  Step 2: Semantic SQL と通常の SQL を比べる
--
-- 同じ問い「年末商戦（3Q）の大分類別の 販売金額・配荷店舗数・平均単価」を3通りで書く。
--   (A) 通常の SQL       … 物理テーブルを自分で JOIN して集計する
--   (B) SEMANTIC_VIEW() 句 … SV のディメンションとメトリクスを指定する
--   (C) SV に対する標準 SQL … SV をビューのように FROM に書く（メトリクスは AGG() で包む）
-- (B) と (C) を合わせて「Semantic SQL」と呼ぶ。中では同じ書き換えが行われる。
--
-- Step 1（01 の確認 2）では、全体の合計が物理テーブルと一致することを確かめた（JOIN なし）。
-- ここでは、ディメンションを付けて JOIN が起きても一致するかと、書き方で何が変わるかを見る。
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- (A) 通常の SQL: JOIN 条件と集計式を毎回自分で書く
-- -----------------------------------------------------------------------------
SELECT
  c.MAJOR_CATEGORY_JA                                      AS major_category,
  SUM(f.SALES_AMOUNT_USD)                                  AS total_sales,
  COUNT(DISTINCT f.STORE_NO)                               AS store_count,
  DIV0NULL(SUM(f.SALES_AMOUNT_USD), SUM(f.SALES_BOTTLES))  AS avg_bottle_price
FROM LIQUOR_HANDSON.MART.FACT_SALES f
JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
JOIN LIQUOR_HANDSON.MART.DIM_DATE d     ON f.ORDER_DATE    = d.DATE_KEY
WHERE d.FISCAL_QUARTER_JP = '3Q'
GROUP BY c.MAJOR_CATEGORY_JA
ORDER BY total_sales DESC;

-- -----------------------------------------------------------------------------
-- (B) SEMANTIC_VIEW() 句: 「何を見たいか」だけを書く。JOIN と集計式は SV が持っている
-- -----------------------------------------------------------------------------
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category
  METRICS sales.total_sales, sales.store_count, avg_bottle_price
  WHERE dates.fiscal_quarter = '3Q'
)
ORDER BY total_sales DESC;

-- -----------------------------------------------------------------------------
-- (C) SV に対する標準 SQL: BI ツールや SQL に慣れた人向け。メトリクスは AGG() で包む
-- -----------------------------------------------------------------------------
SELECT
  major_category,
  AGG(total_sales)       AS total_sales,
  AGG(store_count)       AS store_count,
  AGG(avg_bottle_price)  AS avg_bottle_price
FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
WHERE fiscal_quarter = '3Q'
GROUP BY major_category
ORDER BY total_sales DESC;

-- -----------------------------------------------------------------------------
-- 3通りの結果が完全に一致することを確かめる
--   販売金額と配荷店舗数を、(A) と (B)、(A) と (C) で比べる。
--   diff_* は「片方にしかない行」の数。0 なら完全に一致している。
--   期待値: rows_a = rows_b = rows_c = 11、diff_a_b = diff_a_c = 0
-- -----------------------------------------------------------------------------
WITH a AS (
  SELECT c.MAJOR_CATEGORY_JA AS major_category,
         SUM(f.SALES_AMOUNT_USD) AS total_sales,
         COUNT(DISTINCT f.STORE_NO) AS store_count
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
  JOIN LIQUOR_HANDSON.MART.DIM_DATE d     ON f.ORDER_DATE    = d.DATE_KEY
  WHERE d.FISCAL_QUARTER_JP = '3Q'
  GROUP BY c.MAJOR_CATEGORY_JA
),
b AS (
  SELECT major_category, total_sales, store_count FROM SEMANTIC_VIEW(
    LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
    DIMENSIONS categories.major_category
    METRICS sales.total_sales, sales.store_count
    WHERE dates.fiscal_quarter = '3Q'
  )
),
c AS (
  SELECT major_category, AGG(total_sales) AS total_sales, AGG(store_count) AS store_count
  FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  WHERE fiscal_quarter = '3Q'
  GROUP BY major_category
)
SELECT
  (SELECT COUNT(*) FROM a) AS rows_a,
  (SELECT COUNT(*) FROM b) AS rows_b,
  (SELECT COUNT(*) FROM c) AS rows_c,
  (SELECT COUNT(*) FROM ((SELECT * FROM a MINUS SELECT * FROM b)
                         UNION ALL
                         (SELECT * FROM b MINUS SELECT * FROM a))) AS diff_a_b,
  (SELECT COUNT(*) FROM ((SELECT * FROM a MINUS SELECT * FROM c)
                         UNION ALL
                         (SELECT * FROM c MINUS SELECT * FROM a))) AS diff_a_c;

-- =============================================================================
-- 通常の SQL で起きやすい「定義のブレ」
-- =============================================================================

-- 例1: 平均単価を AVG(単価列) で出してしまう
--   ・単価列（BOTTLE_RETAIL_USD）は 2025年前半が NULL なので、後半だけの平均になる
--   ・本数で重み付けされない（1本の明細も1,000本の明細も同じ重み）
--   SV の avg_bottle_price は「販売金額 ÷ 販売本数」と定義済みなので、誰が使っても同じ値になる
SELECT
  c.MAJOR_CATEGORY_JA                                      AS major_category,
  ROUND(AVG(f.BOTTLE_RETAIL_USD), 2)                       AS avg_of_price_column,
  ROUND(DIV0NULL(SUM(f.SALES_AMOUNT_USD), SUM(f.SALES_BOTTLES)), 2) AS sv_definition
FROM LIQUOR_HANDSON.MART.FACT_SALES f
JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
GROUP BY c.MAJOR_CATEGORY_JA
ORDER BY major_category;

-- 例2: 「業態別の配荷店舗数」を足し上げて全体の配荷店舗数にしてしまう
--   COUNT(DISTINCT) は足し算できない（1店舗が複数のメーカーの商品を扱うため）
--   SV に聞けば、粒度に応じて正しい COUNT(DISTINCT) が毎回計算される
SELECT SUM(store_count) AS wrong_total_by_summing
FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS vendors.vendor_name
  METRICS sales.store_count
);
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  METRICS sales.store_count
);

-- =============================================================================
-- Semantic SQL の書き方の違い: (B) は他の SQL と組み合わせられる、(C) は制約がある
-- =============================================================================

-- (B) の結果は普通のテーブルとして扱える。外側でウィンドウ関数を使って構成比を出せる
SELECT
  major_category,
  total_sales,
  ROUND(total_sales / SUM(total_sales) OVER (), 4) AS share_of_total
FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category
  METRICS sales.total_sales
  WHERE dates.fiscal_quarter = '3Q'
)
ORDER BY total_sales DESC;

-- (C) ではウィンドウ関数・JOIN・QUALIFY は書けない（エラーになることを確認する）
-- SELECT major_category, AGG(total_sales) / SUM(AGG(total_sales)) OVER () AS share
-- FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
-- GROUP BY major_category;

-- (C) でも HAVING と、ディメンションへの任意の集計（アドホックなメトリクス）は使える
SELECT
  store_format,
  AGG(total_sales)          AS total_sales,
  COUNT(DISTINCT chain_name) AS chain_count
FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
GROUP BY store_format
HAVING AGG(total_sales) > 10000000
ORDER BY total_sales DESC;

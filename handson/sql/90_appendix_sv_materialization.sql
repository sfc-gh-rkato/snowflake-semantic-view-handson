-- =============================================================================
-- 90_appendix_sv_materialization.sql  付録 E（Appendix）: マテリアライゼーションで SV のクエリを速くする  ※GA（2026-11-11）
--
-- 本編（Step 0〜5）には含まない任意の演習。01〜03 の後ならいつでも実行できる（04 の後でもよい）。
--
-- マテリアライゼーション = SV のディメンションとメトリクスを、ある粒度で事前集計して保存したもの。
--   ・SV へのクエリ（SEMANTIC_VIEW() 句・標準 SQL）は、使えるものがあれば自動で書き換えられる
--   ・実体はダイナミックテーブルと同じ仕組みで、MAX_STALENESS 以内に保たれる（自動リフレッシュ）
--   ・より粗い粒度への再集計にも使える（月×大分類×業態 → 大分類だけ、など）
-- 注意:
--   ・Cortex Analyst / Cortex Agents / CoWork が物理 SQL で問い合わせる場合は使われない
--   ・リフレッシュにはウェアハウスのクレジットがかかる（IMMUTABLE WHERE で範囲を絞る）
--   ・CREATE OR REPLACE SEMANTIC VIEW をするとマテリアライゼーションは消える（CREATE OR ALTER を使う）
-- 必要な権限: SV の OWNERSHIP と、スキーマの ADD SEMANTIC VIEW MATERIALIZATION
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- 準備: MAX_STALENESS（許容する古さ）を設定する。未設定だと事前チェックもできない
-- -----------------------------------------------------------------------------
ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES SET MAX_STALENESS = '1 hour';

-- -----------------------------------------------------------------------------
-- 作る前に確かめる: SYSTEM$CHECK_HYPOTHETICAL_SEMANTIC_VIEW_MATERIALIZATION_REWRITE
--   第1引数: 速くしたいクエリ / 第2引数: これから作る ADD MATERIALIZATION 文
--   引数は定数（文字列リテラル）で渡す必要がある
-- -----------------------------------------------------------------------------
-- (a) より粗い粒度への再集計 → ELIGIBLE
SELECT SYSTEM$CHECK_HYPOTHETICAL_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS categories.major_category METRICS sales.total_sales)$$,
  $$ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES ADD MATERIALIZATION mat_check
      WAREHOUSE = COMPUTE_WH
      AS DIMENSIONS dates.year_month, categories.major_category, stores.store_format
         METRICS sales.total_sales, sales.store_count$$) AS a_reaggregate;

-- (b) COUNT(DISTINCT) は同じ粒度なら使えるが、再集計はできない → NON_REAGGREGATABLE_METRIC
SELECT SYSTEM$CHECK_HYPOTHETICAL_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS categories.major_category METRICS sales.store_count)$$,
  $$ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES ADD MATERIALIZATION mat_check
      WAREHOUSE = COMPUTE_WH
      AS DIMENSIONS dates.year_month, categories.major_category, stores.store_format
         METRICS sales.total_sales, sales.store_count$$) AS b_count_distinct;

-- (c) マテリアライゼーションにないディメンション → MISSING_DIMENSION
SELECT SYSTEM$CHECK_HYPOTHETICAL_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS vendors.vendor_name METRICS sales.total_sales)$$,
  $$ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES ADD MATERIALIZATION mat_check
      WAREHOUSE = COMPUTE_WH
      AS DIMENSIONS dates.year_month, categories.major_category, stores.store_format
         METRICS sales.total_sales, sales.store_count$$) AS c_missing_dimension;

-- -----------------------------------------------------------------------------
-- 作成: 月 × 大分類 × 業態 の加算可能なメトリクスを事前集計する
--   IMMUTABLE WHERE: 「もう変わらない行」を宣言し、リフレッシュの範囲を絞る（強く推奨）
--   ここでは 2025年11月までの発注は確定済みとみなす
--   ※ このファイルを再実行する場合は、先に次の1行を実行する
--   -- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES DROP MATERIALIZATION mat_month_category_format;
-- -----------------------------------------------------------------------------
ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  ADD MATERIALIZATION mat_month_category_format
  WAREHOUSE = COMPUTE_WH
  IMMUTABLE WHERE (year_month < '2025-12')
  AS
    DIMENSIONS dates.year_month, categories.major_category, stores.store_format
    METRICS sales.total_sales, sales.total_bottles, sales.total_volume_l, sales.order_lines;
-- → 複数のエンティティにまたがるため REFRESH_MODE は自動で FULL になる（メッセージが表示される）

-- 状態を見る（state = ACTIVE、stale_by = 最後のリフレッシュからの経過時間）
SHOW MATERIALIZATIONS IN SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES;

-- リフレッシュ履歴（NAME にはマテリアライゼーション名だけを渡す。USE SCHEMA 済みであること）
SELECT name, state, refresh_action, refresh_start_time, refresh_end_time, warehouse
FROM TABLE(INFORMATION_SCHEMA.SEMANTIC_VIEW_MATERIALIZATION_REFRESH_HISTORY(NAME => 'MAT_MONTH_CATEGORY_FORMAT'))
ORDER BY refresh_start_time DESC;

-- -----------------------------------------------------------------------------
-- 作った後に確かめる: SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE（クエリ, SV名, マテリアライゼーション名）
-- -----------------------------------------------------------------------------
-- (d) 大分類だけ（再集計）→ ELIGIBLE
SELECT SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS categories.major_category METRICS sales.total_sales, sales.total_bottles)$$,
  'LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES', 'MAT_MONTH_CATEGORY_FORMAT') AS d_major_category;

-- (e) 年末商戦を fiscal_quarter で絞る → FILTER_NOT_COVERED（fiscal_quarter を物理化していない）
SELECT SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS categories.major_category METRICS sales.total_sales
      WHERE dates.fiscal_quarter = '3Q')$$,
  'LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES', 'MAT_MONTH_CATEGORY_FORMAT') AS e_fiscal_quarter;

-- (f) 同じ期間を year_month で絞る → ELIGIBLE（物理化した列で絞れば使える）
SELECT SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS categories.major_category METRICS sales.total_sales
      WHERE dates.year_month BETWEEN '2025-10' AND '2025-12')$$,
  'LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES', 'MAT_MONTH_CATEGORY_FORMAT') AS f_year_month;

-- (g) 標準 SQL でも書き換えられる → ELIGIBLE
SELECT SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT store_format, AGG(total_sales) FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES GROUP BY store_format$$,
  'LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES', 'MAT_MONTH_CATEGORY_FORMAT') AS g_standard_sql;

-- (h) 派生メトリクス（avg_bottle_price）はマテリアライゼーションに入っていない → MISSING_METRIC
SELECT SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE(
  $$SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
      DIMENSIONS categories.major_category METRICS avg_bottle_price)$$,
  'LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES', 'MAT_MONTH_CATEGORY_FORMAT') AS h_derived_metric;

-- -----------------------------------------------------------------------------
-- 効果を測る: 結果キャッシュを切って、同じ結果になる2つのクエリのスキャン量を比べる
--   1本目: マテリアライゼーションを使う / 2本目: fiscal_quarter の条件で使えなくする（全四半期なので結果は同じ）
-- -----------------------------------------------------------------------------
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category METRICS sales.total_sales, sales.total_bottles)
ORDER BY total_sales DESC;

SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category METRICS sales.total_sales, sales.total_bottles
  WHERE dates.fiscal_quarter IN ('1Q', '2Q', '3Q', '4Q'))
ORDER BY total_sales DESC;

-- スキャン量と所要時間（検証環境での実測: 使う 18,944 バイト / 使わない 41,848,320 バイト。
--   所要時間はこのデータ量だとどちらも 1秒未満で実行ごとにばらつくため、効果は bytes_scanned で見る）
SELECT LEFT(query_text, 80) AS query,
       IFF(query_text ILIKE '%fiscal_quarter%', '使わない', '使う') AS materialization,
       bytes_scanned, rows_produced, total_elapsed_time AS elapsed_ms
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION(RESULT_LIMIT => 20))
WHERE query_text ILIKE 'SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES%'
  AND query_text ILIKE '%METRICS sales.total_sales, sales.total_bottles%'
ORDER BY start_time DESC
LIMIT 2;

-- 実行計画で読み込み先を見る: TableScan の対象が LIQUOR_HANDSON.SEMANTIC.MAT_MONTH_CATEGORY_FORMAT になる
EXPLAIN SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category METRICS sales.total_sales);

ALTER SESSION UNSET USE_CACHED_RESULT;

-- -----------------------------------------------------------------------------
-- マテリアライゼーションにできないもの（エラーになることを確認する）
-- -----------------------------------------------------------------------------
-- 派生メトリクス:
-- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES ADD MATERIALIZATION mat_ng1 WAREHOUSE = COMPUTE_WH
--   AS DIMENSIONS categories.major_category METRICS avg_bottle_price;
-- → global metrics (derived metrics) are not supported in materializations.
--   （派生メトリクスの材料 total_sales と total_bottles を物理化しておけば、元のメトリクスは使える）
--
-- 多対多の先のディメンション:
-- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES ADD MATERIALIZATION mat_ng2 WAREHOUSE = COMPUTE_WH
--   AS DIMENSIONS themes.theme_name METRICS sales.total_sales;
-- → it is related to metric 'SALES.TOTAL_SALES' only through a many-to-many relationship.

-- -----------------------------------------------------------------------------
-- 運用コマンド
-- -----------------------------------------------------------------------------
-- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES REFRESH MATERIALIZATION mat_month_category_format;
-- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES SUSPEND MATERIALIZATION mat_month_category_format;
-- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES RESUME  MATERIALIZATION mat_month_category_format;
-- ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES DROP    MATERIALIZATION mat_month_category_format;

-- -----------------------------------------------------------------------------
-- SV の定義を変更するとき（重要）
--   ・CREATE OR REPLACE SEMANTIC VIEW … マテリアライゼーションがすべて消える
--   ・CREATE OR ALTER SEMANTIC VIEW  … 残る。ただし DDL の末尾に MAX_STALENESS を必ず書く
--       書かないと「MAX_STALENESS を外す」変更とみなされ、次のエラーになる:
--       Cannot unset MAX_STALENESS on semantic view while materializations exist.
--       （エラーでも "Partial updates may have been applied" と表示されるので注意）
--   ・マテリアライゼーションが使っているメトリクス・ディメンションの式を変えると、
--     クエリはすぐに使わなくなり、次のリフレッシュで SUSPENDED になる
--     → 定義を戻して RESUME するか、DROP して ADD し直す
-- このファイルの後で 03_sv_many_to_many.sql や 04_agent_cowork.sql の DDL を再実行する場合は、
-- 末尾の MAX_STALENESS 行のコメントを外す。
-- -----------------------------------------------------------------------------

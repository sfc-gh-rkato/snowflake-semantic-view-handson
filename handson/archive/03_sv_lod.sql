-- =============================================================================
-- 【本編から除外（2026-11-30）】
--   Cortex Agent（と CoWork）は SV の LOD を使わないため、ハンズオン本編から外した。
--   検証環境での確認: エージェントに渡る SV の定義に LOD のメトリクス・ディメンションは含まれない。
--   「SEMANTIC_VIEW 句で LOD メトリクスを使って」と指示しても、エージェントの SQL 実行ツールが
--   SQL_ARBITRARY_BLOCKED で拒否する。
--   Cortex Agent が LOD に対応したら、このファイルを Step 3 として戻す。
--   単独で試す場合: sql/01_sv_basic.sql の後に実行する（本編の 03 以降の DDL には LOD を含まないため、
--   03 を実行すると LOD の定義は消える）。解説は archive/README_LOD.md を参照。
-- =============================================================================
-- 03_sv_lod.sql  Step 3: LOD（Level of Detail）メトリクスを追加する  ※Preview 機能
--
-- CREATE OR ALTER で Step 1 の定義に LOD を足す（「★Step 3」の行が追加分）。
--   CREATE OR ALTER は「この定義の状態にそろえる」宣言的な DDL。
--   権限やマテリアライゼーションを保ったまま変更できる（CREATE OR ALTER 自体も Preview）。
--
-- LOD の4つの形
--   FIXED DIMENSIONS (d)   … 粒度を d に固定。WHERE の前に計算 → 店舗規模など「属性」に向く
--   FIXED DIMENSIONS ()    … 全体で1つの値。WHERE の前に計算 → 全体合計・全店舗数
--   INCLUDE DIMENSIONS (d) … クエリの粒度 + d で計算してから集約。WHERE の後 → 店舗あたり平均
--   EXCLUDE DIMENSIONS (d) … クエリの粒度 − d で計算。WHERE の後 → シェア・構成比
-- 注意: LOD は SV に対する SQL でのみ使える。Cortex Analyst / Cortex Agents はまだ使わない。
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

CREATE OR ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES

  TABLES (
    sales AS LIQUOR_HANDSON.MART.FACT_SALES
      PRIMARY KEY (SALES_LINE_ID)
      COMMENT = 'アイオワ州の酒類小売店から州への発注明細（2025年1〜12月）。1行 = 請求書の1明細。消費者の購買データではない',
    dates AS LIQUOR_HANDSON.MART.DIM_DATE
      PRIMARY KEY (DATE_KEY)
      COMMENT = '日付カレンダー。日本の年度（4月始まり）と米国の祝日を持つ',
    stores AS LIQUOR_HANDSON.MART.DIM_STORE
      PRIMARY KEY (STORE_NO)
      COMMENT = '発注した小売店舗。チェーンと業態（日本の業態区分に近づけた分類）を持つ',
    products AS LIQUOR_HANDSON.MART.DIM_PRODUCT
      PRIMARY KEY (ITEM_NO)
      COMMENT = '商品（SKU）。日本語の商品名、容量帯、日本ブランドかどうかを持つ',
    categories AS LIQUOR_HANDSON.MART.DIM_CATEGORY
      PRIMARY KEY (CATEGORY_CODE)
      COMMENT = '酒類カテゴリ。大分類（ウイスキー等）と米国産/輸入の区分を持つ',
    vendors AS LIQUOR_HANDSON.MART.DIM_VENDOR
      PRIMARY KEY (VENDOR_NO)
      WITH SYNONYMS = ('メーカー', 'サプライヤー')
      COMMENT = 'メーカー・供給元（州に商品を卸す会社）'
  )

  RELATIONSHIPS (
    sales_to_dates      AS sales (ORDER_DATE)    REFERENCES dates,
    sales_to_stores     AS sales (STORE_NO)      REFERENCES stores,
    sales_to_products   AS sales (ITEM_NO)       REFERENCES products,
    sales_to_categories AS sales (CATEGORY_CODE) REFERENCES categories,
    sales_to_vendors    AS sales (VENDOR_NO)     REFERENCES vendors
  )

  FACTS (
    sales.sales_amount  AS SALES_AMOUNT_USD
      COMMENT = '販売金額（USD）。返品はマイナス',
    sales.sales_bottles AS SALES_BOTTLES
      COMMENT = '販売本数。返品はマイナス',
    sales.sales_volume_l AS SALES_VOLUME_L
      COMMENT = '販売容量（リットル）',
    PRIVATE sales.amount_with_cost AS IFF(BOTTLE_COST_USD IS NULL, NULL, SALES_AMOUNT_USD)
      COMMENT = '仕入単価が分かる明細の販売金額（粗利率の分母）。2025年7月以降のみ',
    PRIVATE sales.cost_amount AS BOTTLE_COST_USD * SALES_BOTTLES
      COMMENT = '州の仕入金額（USD）。2025年7月以降のみ',
    sales.exclude_returns LABELS = (FILTER) AS NOT IS_RETURN
      COMMENT = '返品の明細を除く',
    -- ★Step 3: LOD の材料。LOD は物理列を直接参照できないため、ファクトとして定義する
    PRIVATE sales.store_key AS STORE_NO
      COMMENT = '店舗番号（LOD の集計用）',
    PRIVATE sales.item_key AS ITEM_NO
      COMMENT = '商品番号（LOD の集計用）',
    -- ★Step 3: FIXED DIMENSIONS () … 切り口や WHERE に関係なく「全体」で計算する
    grand_total_sales AS SUM(sales.sales_amount) FIXED DIMENSIONS ()
      COMMENT = '年間・全店舗・全商品の販売金額合計（WHERE の影響を受けない）',
    all_store_count AS COUNT(DISTINCT sales.store_key) FIXED DIMENSIONS ()
      COMMENT = '発注実績のある全店舗数（WHERE の影響を受けない）。配荷率の分母'
  )

  DIMENSIONS (
    dates.order_date AS DATE_KEY
      COMMENT = '発注日',
    dates.year_month AS YEAR_MONTH
      COMMENT = '発注年月（YYYY-MM）',
    dates.month AS MONTH
      COMMENT = '発注月（1〜12）',
    dates.fiscal_year AS FISCAL_YEAR_JP
      COMMENT = '日本の年度（4月始まり）。2025年1〜3月は2024年度、2025年4〜12月は2025年度'
      SAMPLE_VALUES ('2024', '2025') IS_ENUM,
    dates.fiscal_half AS FISCAL_HALF_JP
      COMMENT = '年度の上期（4〜9月）/ 下期（10〜3月）'
      SAMPLE_VALUES ('上期', '下期') IS_ENUM,
    dates.fiscal_quarter AS FISCAL_QUARTER_JP
      COMMENT = '年度の四半期。1Q=4〜6月、2Q=7〜9月、3Q=10〜12月（年末商戦）、4Q=1〜3月'
      SAMPLE_VALUES ('1Q', '2Q', '3Q', '4Q') IS_ENUM,
    dates.day_of_week AS DAY_OF_WEEK_JA
      COMMENT = '曜日（月〜日）。発注データのため土日はほぼゼロ'
      SAMPLE_VALUES ('月', '火', '水', '木', '金', '土', '日') IS_ENUM,
    dates.us_holiday_name AS US_HOLIDAY_NAME
      COMMENT = '米国の連邦祝日名。祝日でない日は NULL',
    stores.store_no AS STORE_NO
      COMMENT = '店舗番号',
    stores.store_name AS STORE_NAME
      COMMENT = '店舗名（英語の登録名）',
    stores.chain_name AS CHAIN_NAME_JA
      COMMENT = 'チェーン名（日本語）。チェーンに属さない店は「独立店」'
      SAMPLE_VALUES ('独立店', 'ケイシーズ', 'ハイヴィー', 'フェアウェイ', 'ウォルマート'),
    stores.store_format AS STORE_FORMAT_JA
      COMMENT = '業態。日本の業態区分に近づけた分類'
      SAMPLE_VALUES ('酒類専門店', 'スーパー', 'コンビニ・ガソリンスタンド', 'GMS・ディスカウント', 'ドラッグストア', '会員制倉庫', 'その他') IS_ENUM,
    stores.city AS CITY
      COMMENT = '店舗の所在市（英語）',
    stores.county AS COUNTY_NAME
      COMMENT = '店舗の所在郡（英語）',
    products.item_no AS ITEM_NO
      COMMENT = '商品番号（SKU）',
    products.item_name AS ITEM_NAME_JA
      COMMENT = '商品名（日本語）',
    products.item_name_en AS ITEM_NAME_EN
      COMMENT = '商品名（英語の登録名）',
    products.volume_band AS VOLUME_BAND_JA
      COMMENT = 'ボトル容量の区分'
      SAMPLE_VALUES ('100ml以下', '101〜375ml', '376〜750ml', '751〜1000ml', '1001ml以上') IS_ENUM,
    products.is_japanese_brand LABELS = (FILTER) AS COALESCE(IS_JAPANESE_BRAND, FALSE)
      COMMENT = '日本ブランドの商品（響・山崎・ニッカ・いいちこ等）なら TRUE。フィルタとしても使える',
    categories.category_name AS CATEGORY_NAME_JA
      COMMENT = 'カテゴリ名（日本語。例: ストレート・バーボン）',
    categories.major_category AS MAJOR_CATEGORY_JA
      COMMENT = '酒類の大分類'
      SAMPLE_VALUES ('ウイスキー', 'ウォッカ', 'テキーラ・メスカル', 'リキュール', 'ラム', 'ジン', 'ブランデー', 'カクテル・RTD', 'その他スピリッツ', '特別パッケージ', '特別注文品') IS_ENUM,
    categories.origin_type AS ORIGIN_TYPE_JA
      COMMENT = '米国産 / 輸入 / 区分なし（カテゴリコードからの推定）'
      SAMPLE_VALUES ('米国産', '輸入', '区分なし') IS_ENUM,
    vendors.vendor_name AS VENDOR_NAME_JA
      COMMENT = 'メーカー・供給元名（日本語）'
      SAMPLE_VALUES ('ディアジオ・アメリカズ', 'サゼラック', 'ジムビーム・ブランズ', 'ヘブンヒル・ブランズ'),
    vendors.vendor_name_en AS VENDOR_NAME_EN
      COMMENT = 'メーカー・供給元名（英語の登録名）',
    -- ★Step 3: FIXED DIMENSIONS (店舗) … 店舗ごとに計算した値を、店舗の「属性」として使う
    store_annual_sales AS SUM(sales.sales_amount) FIXED DIMENSIONS (stores.store_no)
      COMMENT = '店舗の年間販売金額（USD、全カテゴリ合計）。WHERE の前に計算されるため、商品を絞り込んでも店舗の規模を表す',
    store_size_tier AS CASE WHEN SUM(sales.sales_amount) >= 500000 THEN 'A: 年商50万USD以上'
                            WHEN SUM(sales.sales_amount) >= 100000 THEN 'B: 年商10万〜50万USD'
                            ELSE 'C: 年商10万USD未満' END
      FIXED DIMENSIONS (stores.store_no)
      COMMENT = '店舗規模ランク。店舗の年間販売金額（全カテゴリ）で A/B/C に区分'
  )

  METRICS (
    sales.total_sales AS SUM(sales.sales_amount)
      WITH SYNONYMS = ('販売金額', '売上金額')
      COMMENT = '販売金額の合計（USD）。返品を差し引いた純額',
    sales.total_bottles AS SUM(sales.sales_bottles)
      COMMENT = '販売本数の合計',
    sales.total_volume_l AS SUM(sales.sales_volume_l)
      COMMENT = '販売容量の合計（リットル）',
    sales.order_lines AS COUNT(sales.SALES_LINE_ID)
      COMMENT = '発注明細の件数',
    sales.invoice_count AS COUNT(DISTINCT sales.INVOICE_ID)
      COMMENT = '請求書（発注）の件数',
    sales.store_count AS COUNT(DISTINCT sales.STORE_NO)
      WITH SYNONYMS = ('配荷店舗数', '取扱店舗数')
      COMMENT = '発注のあった店舗数（配荷店舗数）',
    sales.sku_count AS COUNT(DISTINCT sales.ITEM_NO)
      WITH SYNONYMS = ('SKU数')
      COMMENT = '発注のあった商品（SKU）の数',
    sales.state_gross_margin_rate AS DIV0NULL(SUM(sales.amount_with_cost) - SUM(sales.cost_amount), SUM(sales.amount_with_cost))
      COMMENT = '州の粗利率（販売金額 − 仕入金額）÷ 販売金額。仕入単価がある2025年7月以降の明細のみで計算',
    avg_bottle_price AS DIV0NULL(sales.total_sales, sales.total_bottles)
      COMMENT = '1本あたりの平均販売単価（USD）= 販売金額 ÷ 販売本数',
    sales_per_store AS DIV0NULL(sales.total_sales, sales.store_count)
      COMMENT = '配荷店舗あたり販売金額（USD）= 販売金額 ÷ 配荷店舗数。商品の「回転力」の目安',
    -- ★Step 3: EXCLUDE … クエリの切り口から「メーカー」を外した合計を分母にする ＝ その切り口の中でのシェア
    vendor_share AS SUM(sales.sales_amount) / AVG(SUM(sales.sales_amount) EXCLUDE DIMENSIONS (vendors.vendor_name))
      WITH SYNONYMS = ('メーカーシェア')
      COMMENT = 'メーカーシェア。同じ行の他の切り口（大分類・業態など）の販売金額に占める、そのメーカーの割合。vendor_name と一緒に使う',
    -- ★Step 3: FIXED () を分母にする … WHERE で絞っても分母は全体のまま
    share_of_grand_total AS DIV0NULL(SUM(sales.sales_amount), AVG(grand_total_sales))
      COMMENT = '年間の全体販売金額に対する構成比。WHERE で絞り込んでも分母は全体のまま',
    distribution_rate AS DIV0NULL(COUNT(DISTINCT sales.store_key), AVG(all_store_count))
      WITH SYNONYMS = ('配荷率')
      COMMENT = '配荷率 = 発注のあった店舗数 ÷ 発注実績のある全店舗数（2,243店）',
    -- ★Step 3: FIXED (店舗) の平均 … 商品を絞り込んでも「店舗全体の規模」で平均する
    avg_store_annual_sales AS AVG(store_annual_sales)
      COMMENT = '店舗の年間販売金額（全カテゴリ）の平均。対象の店舗は WHERE で決まるが、金額は絞り込み前の店舗全体の売上',
    -- ★Step 3: INCLUDE (店舗) … 店舗ごとに計算してから平均・中央値をとる（WHERE が効く）
    avg_sales_per_store AS AVG(SUM(sales.sales_amount) INCLUDE DIMENSIONS (stores.store_no))
      COMMENT = '店舗あたり販売金額の平均（絞り込み後の売上で計算）。sales_per_store と同じ値になる',
    median_sales_per_store AS MEDIAN(SUM(sales.sales_amount) INCLUDE DIMENSIONS (stores.store_no))
      COMMENT = '店舗あたり販売金額の中央値（絞り込み後の売上で計算）。少数の大型店に引っ張られない',
    avg_sku_per_store AS AVG(COUNT(DISTINCT sales.item_key) INCLUDE DIMENSIONS (stores.store_no))
      WITH SYNONYMS = ('品揃え数', '平均取扱SKU数')
      COMMENT = '1店舗あたりの平均取扱SKU数（品揃えの広さ）。店舗ごとに SKU 数を数えてから平均する'
  )

  COMMENT = 'アイオワ州の酒類発注データ（2025年）のスタースキーマ。カテゴリ・メーカー・店舗業態別の販売金額、本数、配荷店舗数を分析する'

  AI_SQL_GENERATION '金額はすべて米ドル（USD）で、円には換算しない。年度は日本式の4月始まり（fiscal_year）を使う。データは2025年1月1日〜12月31日のみで、「今年度」は2025年度（2025年4月〜12月分のみ存在）を指す。「年末商戦」は fiscal_quarter = 3Q（10〜12月）を指す。返品は指定がなければ含めた純額で集計する。金額は小数点以下2桁に丸める。'
  AI_QUESTION_CATEGORIZATION 'このデータは小売店から州への発注記録であり、消費者の年齢・性別、来店客数、小売店の利益は含まれない。これらを尋ねる質問には、データに含まれないため回答できないと伝える。「売上」は販売金額（USD）と解釈する。'
;

-- =============================================================================
-- 確認 1: EXCLUDE … ウイスキー内のメーカーシェア
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category, vendors.vendor_name
  METRICS sales.total_sales, vendor_share
  WHERE categories.major_category = 'ウイスキー'
)
ORDER BY total_sales DESC
LIMIT 5;

-- シェアの合計が大分類ごとに 1.0 になることを確認する
SELECT major_category, ROUND(SUM(vendor_share), 6) AS share_sum
FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category, vendors.vendor_name
  METRICS vendor_share
)
GROUP BY major_category
ORDER BY major_category;

-- 同じ計算を通常の SQL で書くと: ウィンドウ関数で「メーカーを外した合計」を作る
SELECT major_category, vendor_name, total_sales,
       total_sales / SUM(total_sales) OVER (PARTITION BY major_category) AS vendor_share
FROM (
  SELECT c.MAJOR_CATEGORY_JA AS major_category, v.VENDOR_NAME_JA AS vendor_name,
         SUM(f.SALES_AMOUNT_USD) AS total_sales
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
  JOIN LIQUOR_HANDSON.MART.DIM_VENDOR v   ON f.VENDOR_NO     = v.VENDOR_NO
  GROUP BY 1, 2
)
WHERE major_category = 'ウイスキー'
ORDER BY total_sales DESC
LIMIT 5;

-- =============================================================================
-- 確認 2: FIXED () … 配荷率（分母は常に全 2,243 店）
--   年末商戦（3Q）のウイスキーで、メーカーごとの配荷率
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS vendors.vendor_name
  METRICS sales.total_sales, sales.store_count, distribution_rate
  WHERE categories.major_category = 'ウイスキー' AND dates.fiscal_quarter = '3Q'
)
ORDER BY total_sales DESC
LIMIT 5;

-- FIXED () は WHERE の前に計算される: 3Q に絞っても share_of_grand_total の分母は「年間の全体」
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category
  METRICS sales.total_sales, share_of_grand_total
  WHERE dates.fiscal_quarter = '3Q'
)
ORDER BY total_sales DESC
LIMIT 5;

-- =============================================================================
-- 確認 3: FIXED (店舗) と INCLUDE (店舗) の違い … WHERE の効き方
--   ウイスキーに絞ったとき、業態別に「店舗あたり」の値を比べる
--   ・avg_store_annual_sales（FIXED）   … 店舗の全カテゴリの年商で平均（ウイスキーの絞り込みは無視）
--   ・avg_sales_per_store（INCLUDE）    … 店舗ごとのウイスキー売上で平均
--   ・median_sales_per_store（INCLUDE） … 同じく中央値
--   ・avg_sku_per_store（INCLUDE）      … 店舗ごとのウイスキー SKU 数の平均（品揃え数）
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS stores.store_format
  METRICS sales.total_sales, sales.store_count,
          avg_store_annual_sales, avg_sales_per_store, sales_per_store,
          median_sales_per_store, avg_sku_per_store
  WHERE categories.major_category = 'ウイスキー'
)
ORDER BY total_sales DESC;

-- 同じ計算を通常の SQL で書くと: 店舗単位のサブクエリを2つ作って結合する
WITH store_annual AS (      -- FIXED (店舗): WHERE の前、全カテゴリ
  SELECT STORE_NO, SUM(SALES_AMOUNT_USD) AS annual_sales
  FROM LIQUOR_HANDSON.MART.FACT_SALES
  GROUP BY STORE_NO
),
store_whisky AS (           -- INCLUDE (店舗): WHERE の後、ウイスキーのみ
  SELECT f.STORE_NO, s.STORE_FORMAT_JA,
         SUM(f.SALES_AMOUNT_USD)    AS whisky_sales,
         COUNT(DISTINCT f.ITEM_NO)  AS whisky_skus
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.DIM_STORE s    ON f.STORE_NO      = s.STORE_NO
  JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
  WHERE c.MAJOR_CATEGORY_JA = 'ウイスキー'
  GROUP BY f.STORE_NO, s.STORE_FORMAT_JA
)
SELECT w.STORE_FORMAT_JA         AS store_format,
       SUM(w.whisky_sales)       AS total_sales,
       COUNT(*)                  AS store_count,
       AVG(a.annual_sales)       AS avg_store_annual_sales,
       AVG(w.whisky_sales)       AS avg_sales_per_store,
       MEDIAN(w.whisky_sales)    AS median_sales_per_store,
       AVG(w.whisky_skus)        AS avg_sku_per_store
FROM store_whisky w
JOIN store_annual a ON w.STORE_NO = a.STORE_NO
GROUP BY w.STORE_FORMAT_JA
ORDER BY total_sales DESC;

-- =============================================================================
-- 確認 4: FIXED (店舗) のディメンション … 店舗規模ランク別に日本ブランドの売れ方を見る
--   規模ランクは「店舗の全カテゴリの年商」で決まるので、日本ブランドに絞っても変わらない
--   ※ distribution_rate の分母は FIXED () = 全 2,243 店。ランク内の配荷率ではない点に注意
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS store_size_tier
  METRICS sales.total_sales, sales.store_count, distribution_rate, sales_per_store
  WHERE products.is_japanese_brand
)
ORDER BY store_size_tier;

-- 参考: ランクごとの全店舗数（ランク内の配荷率 = 上の store_count ÷ これ）
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS store_size_tier
  METRICS sales.store_count
)
ORDER BY store_size_tier;

-- LOD のディメンションは WHERE にも使える（年商50万USD以上の店舗だけ）
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS stores.store_format
  METRICS sales.total_sales, sales.store_count
  WHERE store_annual_sales >= 500000
)
ORDER BY total_sales DESC;

-- 標準 SQL でも LOD メトリクスを使える（AGG で包む。エンティティ名は付けない）
SELECT store_size_tier, AGG(total_sales) AS total_sales, AGG(distribution_rate) AS distribution_rate
FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
GROUP BY store_size_tier
ORDER BY store_size_tier;

-- =============================================================================
-- 落とし穴
-- =============================================================================
-- (1) EXCLUDE したディメンションがクエリにないと、分母 = 分子になり常に 1.0
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category
  METRICS sales.total_sales, vendor_share
)
ORDER BY total_sales DESC
LIMIT 3;

-- (2) クエリの中で LOD に式を重ねることはできない（区分は SV 側で store_size_tier のように定義する）
-- SELECT * FROM SEMANTIC_VIEW(
--   LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
--   DIMENSIONS CASE WHEN store_annual_sales >= 500000 THEN '大' ELSE '小' END AS size
--   METRICS sales.total_sales
-- );
-- → Invalid usage of LOD expression ... A reference to an LOD expression must appear by itself
--   in DIMENSIONS or FACTS, or as the sole argument of an aggregate function in METRICS.

-- (3) LOD のディメンション（store_size_tier）と INCLUDE / EXCLUDE のメトリクスは同じクエリで使えない
-- SELECT * FROM SEMANTIC_VIEW(
--   LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
--   DIMENSIONS store_size_tier
--   METRICS avg_sku_per_store
-- );
-- → LOD dimension expression 'STORE_SIZE_TIER' cannot be queried together with the
--   INCLUDE DIMENSIONS or EXCLUDE DIMENSIONS LOD expression ...
--   （通常のメトリクスと FIXED を使うメトリクスとは組み合わせられる）

-- =============================================================================
-- 01_sv_basic.sql  Step 1: 基本のセマンティックビューを作る
--
-- 学ぶこと
--   ・論理テーブル（TABLES）と主キー ………… 粒度と結合のルールを SV に教える
--   ・リレーションシップ（RELATIONSHIPS） … AI も人も「どう結合するか」を書かなくてよくなる
--   ・ファクト（FACTS）……………………………… 行レベルの値。PRIVATE で利用者から隠せる
--   ・ディメンション（DIMENSIONS）………… 集計の切り口。COMMENT と SAMPLE_VALUES が AI の精度を上げる
--   ・メトリクス（METRICS）………………………… 集計の定義を1か所に固定する（誰が使っても同じ数字）
--   ・フィルタ（LABELS = (FILTER)）…… よく使う条件に名前を付ける
--   ・カスタム指示（AI_SQL_GENERATION / AI_QUESTION_CATEGORIZATION）
--
-- ベストプラクティス（Snowflake ドキュメント「Best practices for modeling semantic views」）
--   ・説明（COMMENT）が精度に最も効く。テーブル・列の全てにビジネスの言葉で書く
--   ・シノニムは業界用語・社内用語に限る（自動生成はしない）
--   ・メトリクスとフィルタは積極的に定義する
--   ・値の種類が少ない列は SAMPLE_VALUES（全量なら IS_ENUM）を付ける
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

CREATE OR REPLACE SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES

  -- ---------------------------------------------------------------------------
  -- 論理テーブル: 主キーを必ず書く（関係の向き＝粒度の判定に使われる）
  -- ---------------------------------------------------------------------------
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

  -- ---------------------------------------------------------------------------
  -- リレーションシップ: FACT（多）→ DIM（1）。名前を付けておくと後で参照できる
  -- ---------------------------------------------------------------------------
  RELATIONSHIPS (
    sales_to_dates      AS sales (ORDER_DATE)    REFERENCES dates,
    sales_to_stores     AS sales (STORE_NO)      REFERENCES stores,
    sales_to_products   AS sales (ITEM_NO)       REFERENCES products,
    sales_to_categories AS sales (CATEGORY_CODE) REFERENCES categories,
    sales_to_vendors    AS sales (VENDOR_NO)     REFERENCES vendors
  )

  -- ---------------------------------------------------------------------------
  -- ファクト: 行レベルの値。原価は PRIVATE にしてメトリクスの材料としてだけ使う
  -- ---------------------------------------------------------------------------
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
    -- フィルタ: よく使う条件に名前を付ける
    sales.exclude_returns LABELS = (FILTER) AS NOT IS_RETURN
      COMMENT = '返品の明細を除く'
  )

  -- ---------------------------------------------------------------------------
  -- ディメンション: 分析の切り口
  -- ---------------------------------------------------------------------------
  DIMENSIONS (
    -- 日付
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
    -- 店舗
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
    -- 商品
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
    -- カテゴリ
    categories.category_name AS CATEGORY_NAME_JA
      COMMENT = 'カテゴリ名（日本語。例: ストレート・バーボン）',
    categories.major_category AS MAJOR_CATEGORY_JA
      COMMENT = '酒類の大分類'
      SAMPLE_VALUES ('ウイスキー', 'ウォッカ', 'テキーラ・メスカル', 'リキュール', 'ラム', 'ジン', 'ブランデー', 'カクテル・RTD', 'その他スピリッツ', '特別パッケージ', '特別注文品') IS_ENUM,
    categories.origin_type AS ORIGIN_TYPE_JA
      COMMENT = '米国産 / 輸入 / 区分なし（カテゴリコードからの推定）'
      SAMPLE_VALUES ('米国産', '輸入', '区分なし') IS_ENUM,
    -- メーカー
    vendors.vendor_name AS VENDOR_NAME_JA
      COMMENT = 'メーカー・供給元名（日本語）'
      SAMPLE_VALUES ('ディアジオ・アメリカズ', 'サゼラック', 'ジムビーム・ブランズ', 'ヘブンヒル・ブランズ'),
    vendors.vendor_name_en AS VENDOR_NAME_EN
      COMMENT = 'メーカー・供給元名（英語の登録名）'
  )

  -- ---------------------------------------------------------------------------
  -- メトリクス: 集計の定義。ここに書いた式が「全員の共通の数字」になる
  -- ---------------------------------------------------------------------------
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
    -- 派生メトリクス（テーブル名なし）: メトリクス同士の計算
    avg_bottle_price AS DIV0NULL(sales.total_sales, sales.total_bottles)
      COMMENT = '1本あたりの平均販売単価（USD）= 販売金額 ÷ 販売本数',
    sales_per_store AS DIV0NULL(sales.total_sales, sales.store_count)
      COMMENT = '配荷店舗あたり販売金額（USD）= 販売金額 ÷ 配荷店舗数。商品の「回転力」の目安'
  )

  COMMENT = 'アイオワ州の酒類発注データ（2025年）のスタースキーマ。カテゴリ・メーカー・店舗業態別の販売金額、本数、配荷店舗数を分析する'

  -- ---------------------------------------------------------------------------
  -- カスタム指示: SQL 生成用と質問分類用は分けて書く（混ぜるのが典型的な失敗）
  -- ---------------------------------------------------------------------------
  AI_SQL_GENERATION '金額はすべて米ドル（USD）で、円には換算しない。年度は日本式の4月始まり（fiscal_year）を使う。データは2025年1月1日〜12月31日のみで、「今年度」は2025年度（2025年4月〜12月分のみ存在）を指す。「年末商戦」は fiscal_quarter = 3Q（10〜12月）を指す。返品は指定がなければ含めた純額で集計する。金額は小数点以下2桁に丸める。'
  AI_QUESTION_CATEGORIZATION 'このデータは小売店から州への発注記録であり、消費者の年齢・性別、来店客数、小売店の利益は含まれない。これらを尋ねる質問には、データに含まれないため回答できないと伝える。「売上」は販売金額（USD）と解釈する。'
;

-- -----------------------------------------------------------------------------
-- 確認 1: SV の中身を見る
-- -----------------------------------------------------------------------------
DESCRIBE SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES;
SHOW SEMANTIC METRICS IN LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES;
SHOW SEMANTIC DIMENSIONS IN LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES;

-- -----------------------------------------------------------------------------
-- 確認 2: 合計がテーブルと一致するか（期待値: 2行とも 424,814,286.01 / 30,440,723 / 2,243 / 5,048）
--   1行目は物理テーブルを通常の SQL で集計し、2行目は SV のメトリクスで集計する。
--   2行が同じ値なら、メトリクスの定義（SUM・COUNT(DISTINCT)）は正しい。
--   メトリクスだけを指定しているので JOIN は起きない。
--   ディメンションを付けて JOIN が起きても一致するかは、Step 2（02_semantic_sql_vs_sql.sql）で確かめる。
-- -----------------------------------------------------------------------------
SELECT 'table' AS source,
       SUM(SALES_AMOUNT_USD)    AS total_sales,
       SUM(SALES_BOTTLES)       AS total_bottles,
       COUNT(DISTINCT STORE_NO) AS store_count,
       COUNT(DISTINCT ITEM_NO)  AS sku_count
FROM LIQUOR_HANDSON.MART.FACT_SALES
UNION ALL
SELECT 'semantic_view', total_sales, total_bottles, store_count, sku_count
FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  METRICS sales.total_sales, sales.total_bottles, sales.store_count, sales.sku_count
);

-- -----------------------------------------------------------------------------
-- 確認 3: 大分類 × 業態の販売金額（年末商戦 = 3Q）
-- -----------------------------------------------------------------------------
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category, stores.store_format
  METRICS sales.total_sales, avg_bottle_price
  WHERE dates.fiscal_quarter = '3Q'
)
ORDER BY total_sales DESC
LIMIT 10;

-- -----------------------------------------------------------------------------
-- 確認 4: フィルタを使う（日本ブランド × 返品除く）
-- -----------------------------------------------------------------------------
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS dates.fiscal_quarter
  METRICS sales.total_sales, sales.store_count
  WHERE products.is_japanese_brand AND sales.exclude_returns
)
ORDER BY fiscal_quarter;

-- -----------------------------------------------------------------------------
-- 確認 5: PRIVATE ファクトは直接は参照できない（エラーになることを確認する）
-- -----------------------------------------------------------------------------
-- SELECT * FROM SEMANTIC_VIEW(
--   LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
--   FACTS sales.cost_amount
-- ) LIMIT 5;

-- -----------------------------------------------------------------------------
-- 確認 6（画面操作）: Snowsight の Semantic Studio で開く
--   1. Snowsight で AI & ML » Cortex Analyst を開き、SV_LIQUOR_SALES（LIQUOR_HANDSON.SEMANTIC）を選ぶ。
--      Workspaces の CoCo に「SV_LIQUOR_SALES を開いて」と頼んでもよい。
--   2. SV が YAML（.sv.yaml）で開く。cortex-project.yaml も自動で作られるが、触らなくてよい。
--   3. ここまでの DDL が YAML でどう表現されているかを見る（README の対応表を参照）。
--      PRIVATE → access_modifier: private_access、LABELS = (FILTER) → labels: [filter]、
--      AI_SQL_GENERATION → module_custom_instructions.sql_generation など。
--   4. Deploy は押さない。Deploy すると SV が YAML の内容で置き換わる。
-- 画面が使えない場合は、SV の YAML を SQL で取り出して同じ点を確認する
-- -----------------------------------------------------------------------------
SELECT SYSTEM$READ_YAML_FROM_SEMANTIC_VIEW('LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES') AS sv_yaml;

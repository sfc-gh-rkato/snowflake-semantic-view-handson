-- =============================================================================
-- 03_sv_many_to_many.sql  Step 3: 多対多リレーションシップ（商品 × 販促テーマ）  ※Preview 機能
--
-- 前提: 00_prep_theme_bridge.sql で MART.DIM_THEME / MART.BRIDGE_PRODUCT_THEME を作成済み
--
-- CREATE OR ALTER で Step 1 の定義に多対多を足す（「★Step 3」の行が追加分）。
--   CREATE OR ALTER は「この定義の状態にそろえる」宣言的な DDL。
--   権限やマテリアライゼーションを保ったまま変更できる（CREATE OR ALTER 自体も Preview）。
--
-- 多対多の定義方法（特別なキーワードは不要。関係のつながり方から自動で判定される）
--   (1) ブリッジテーブル: ブリッジに複合主キーを付け、両側のエンティティへ「多対1」を2本張る
--   (2) 直接: 参照先の列が主キー・UNIQUE でない関係を書く
-- 今回のデータでは、メトリクスは商品ではなく「明細（sales）」にある。そこで
--   sales ─(ITEM_NO、直接の多対多)→ product_themes ─(多対1)→ themes
-- とつなぐ。検証で分かったこと（検証環境、2026-11-30）:
--   ・sales → products ← product_themes → themes のように商品を経由すると「THEMES と SALES は関係がない」エラー
--   ・上記に加えて product_themes → products も張ると「Multi-path in many-to-many relationship」エラー
-- 多対多の経路をまたぐクエリでは、メトリクスの行（明細）が重複しないよう自動で除去される。
-- 注意:
--   ・テーマ別の合計を足しても全体の合計にはならない（1明細が複数テーマで数えられるため）
--   ・多対多の経路をまたぐクエリでは USING 付きのメトリクスは使えない（ドキュメント上の制約）
--   ・主キーでない列に PRIMARY KEY を付けて「通す」と、多対1と誤認され重複が戻る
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
      COMMENT = 'メーカー・供給元（州に商品を卸す会社）',
    -- ★Step 3: 多対多（商品 × 販促テーマ）。ブリッジは「商品 × テーマ」の複合主キー
    themes AS LIQUOR_HANDSON.MART.DIM_THEME
      PRIMARY KEY (THEME_CODE)
      COMMENT = '販促テーマ（飲用シーン・売場企画）。1つの商品が複数のテーマに属する',
    product_themes AS LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME
      PRIMARY KEY (ITEM_NO, THEME_CODE)
      COMMENT = '商品と販促テーマの対応表（ブリッジテーブル）。1行 = 1商品 × 1テーマ'
  )

  RELATIONSHIPS (
    sales_to_dates      AS sales (ORDER_DATE)    REFERENCES dates,
    sales_to_stores     AS sales (STORE_NO)      REFERENCES stores,
    sales_to_products   AS sales (ITEM_NO)       REFERENCES products,
    sales_to_categories AS sales (CATEGORY_CODE) REFERENCES categories,
    sales_to_vendors    AS sales (VENDOR_NO)     REFERENCES vendors,
    -- ★Step 3: 明細からブリッジへ「商品番号」でつなぐ。ブリッジの ITEM_NO は単独では主キーではないので
    --   この関係は「直接の多対多」になる。ブリッジ→テーマは通常の多対1
    sales_to_product_themes  AS sales (ITEM_NO)             REFERENCES product_themes (ITEM_NO),
    product_themes_to_themes AS product_themes (THEME_CODE) REFERENCES themes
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
      COMMENT = '返品の明細を除く'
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
    -- ★Step 3: 販促テーマ（多対多の向こう側のディメンション）
    themes.theme_name AS THEME_NAME_JA
      COMMENT = '販促テーマ名。1つの商品が複数テーマに属するため、テーマ別の合計を足しても全体にはならない'
      SAMPLE_VALUES ('ソーダ割り・ハイボール', 'カクテルベース', 'ストレート・ロック', 'パーティー・ショット', '年末ギフト', 'ミニボトル', '大容量・徳用', '日本ブランド特集') IS_ENUM,
    themes.theme_group AS THEME_GROUP_JA
      COMMENT = 'テーマグループ（飲用シーン / 売場企画）。同じグループ内でも1商品が複数テーマに属する'
      SAMPLE_VALUES ('飲用シーン', '売場企画') IS_ENUM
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
    -- ★Step 3: ブリッジ側のメトリクス（ブリッジの粒度なので重複除去は不要）
    product_themes.themed_sku_count AS COUNT(DISTINCT product_themes.ITEM_NO)
      COMMENT = '販促テーマが付いている商品（SKU）の数'
  )

  COMMENT = 'アイオワ州の酒類発注データ（2025年）のスタースキーマ。カテゴリ・メーカー・店舗業態別の販売金額、本数、配荷店舗数を分析する'

  AI_SQL_GENERATION '金額はすべて米ドル（USD）で、円には換算しない。年度は日本式の4月始まり（fiscal_year）を使う。データは2025年1月1日〜12月31日のみで、「今年度」は2025年度（2025年4月〜12月分のみ存在）を指す。「年末商戦」は fiscal_quarter = 3Q（10〜12月）を指す。返品は指定がなければ含めた純額で集計する。金額は小数点以下2桁に丸める。'
  AI_QUESTION_CATEGORIZATION 'このデータは小売店から州への発注記録であり、消費者の年齢・性別、来店客数、小売店の利益は含まれない。これらを尋ねる質問には、データに含まれないため回答できないと伝える。「売上」は販売金額（USD）と解釈する。'
  -- ※ 付録 E（90_appendix_sv_materialization.sql）でマテリアライゼーションを作った後にこの DDL を再実行するときは、次の行のコメントを外す
  --   （外さないと「MAX_STALENESS を外す変更」とみなされてエラーになる）
  -- MAX_STALENESS = '1 hour'
;

-- =============================================================================
-- 確認 1: 素の JOIN（通常の SQL）だとテーマグループ別の売上が膨らむ
--   1つの明細が「ハイボール」と「ストレート」の両方に属すると、飲用シーンで2回数えられる
-- =============================================================================
SELECT t.THEME_GROUP_JA AS theme_group, SUM(f.SALES_AMOUNT_USD) AS naive_total_sales
FROM LIQUOR_HANDSON.MART.FACT_SALES f
JOIN LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME b ON f.ITEM_NO    = b.ITEM_NO
JOIN LIQUOR_HANDSON.MART.DIM_THEME t            ON b.THEME_CODE = t.THEME_CODE
GROUP BY t.THEME_GROUP_JA
ORDER BY theme_group;

-- 明細レベルの確認: 同じ明細（SALES_LINE_ID）が同じテーマグループに複数回現れていないか
--   dup_theme_count が 2 以上の明細が、素の JOIN で二重計上される明細
SELECT
  f.SALES_LINE_ID,
  f.ITEM_NO,
  p.ITEM_NAME_JA                             AS item_name,
  t.THEME_GROUP_JA                           AS theme_group,
  COUNT(*)                                   AS dup_theme_count,
  LISTAGG(t.THEME_NAME_JA, ' / ') WITHIN GROUP (ORDER BY t.THEME_NAME_JA) AS themes,
  MAX(f.SALES_AMOUNT_USD)                    AS sales_amount,
  SUM(f.SALES_AMOUNT_USD)                    AS counted_amount
FROM LIQUOR_HANDSON.MART.FACT_SALES f
JOIN LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME b ON f.ITEM_NO    = b.ITEM_NO
JOIN LIQUOR_HANDSON.MART.DIM_THEME t            ON b.THEME_CODE = t.THEME_CODE
JOIN LIQUOR_HANDSON.MART.DIM_PRODUCT p          ON f.ITEM_NO    = p.ITEM_NO
GROUP BY f.SALES_LINE_ID, f.ITEM_NO, p.ITEM_NAME_JA, t.THEME_GROUP_JA
HAVING COUNT(*) > 1
ORDER BY dup_theme_count DESC, f.SALES_LINE_ID
LIMIT 20;

-- グループ別の重複サマリ: 重複している明細数と、二重計上で膨らんだ金額
SELECT
  theme_group,
  COUNT(*)                                   AS total_lines,
  COUNT_IF(dup_theme_count > 1)              AS duplicated_lines,
  SUM(counted_amount) - SUM(sales_amount)    AS overcounted_amount
FROM (
  SELECT f.SALES_LINE_ID, t.THEME_GROUP_JA AS theme_group,
         COUNT(*) AS dup_theme_count,
         MAX(f.SALES_AMOUNT_USD) AS sales_amount,
         SUM(f.SALES_AMOUNT_USD) AS counted_amount
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME b ON f.ITEM_NO    = b.ITEM_NO
  JOIN LIQUOR_HANDSON.MART.DIM_THEME t            ON b.THEME_CODE = t.THEME_CODE
  GROUP BY f.SALES_LINE_ID, t.THEME_GROUP_JA
)
GROUP BY theme_group
ORDER BY theme_group;

-- =============================================================================
-- 確認 2: SV に聞くと、明細の重複が自動で除去される
--   期待値: 売場企画 171,062,475.29 / 飲用シーン 384,296,355.34
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS themes.theme_group
  METRICS sales.total_sales, sales.store_count, sales.sku_count
)
ORDER BY theme_group;

-- 通常の SQL で同じ結果を出すには、明細 ID で DISTINCT してから集計する必要がある
SELECT theme_group, SUM(sales_amount) AS total_sales
FROM (
  SELECT DISTINCT f.SALES_LINE_ID, f.SALES_AMOUNT_USD AS sales_amount, t.THEME_GROUP_JA AS theme_group
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME b ON f.ITEM_NO    = b.ITEM_NO
  JOIN LIQUOR_HANDSON.MART.DIM_THEME t            ON b.THEME_CODE = t.THEME_CODE
)
GROUP BY theme_group
ORDER BY theme_group;

-- =============================================================================
-- 確認 3: テーマ別の合計を足しても全体にはならない（正しい動作）
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS themes.theme_group, themes.theme_name
  METRICS sales.total_sales, sales.store_count, product_themes.themed_sku_count
)
ORDER BY theme_group, total_sales DESC;


-- テーマ別の合計を足した値と全体の合計を並べる（足し合わせると全体の約1.9倍になる）
--   期待値: sum_of_themes 823,870,127.51 / overall_total 424,814,286.01 / ratio 1.94
WITH by_theme AS (
  SELECT theme_name, total_sales FROM SEMANTIC_VIEW(
    LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
    DIMENSIONS themes.theme_name
    METRICS sales.total_sales
  )
), overall AS (
  SELECT total_sales FROM SEMANTIC_VIEW(
    LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
    METRICS sales.total_sales
  )
)
SELECT
  SUM(b.total_sales)                                    AS sum_of_themes,
  MAX(o.total_sales)                                    AS overall_total,
  SUM(b.total_sales) - MAX(o.total_sales)               AS diff,
  ROUND(SUM(b.total_sales) / MAX(o.total_sales), 2)     AS ratio
FROM by_theme b CROSS JOIN overall o;

-- 全体の合計は、テーマのディメンションを入れずに聞く（期待値: 424,814,286.01）
--   テーマが付いていない商品（433 SKU、16,698,036.76 USD）は theme_group が NULL の行になる
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  METRICS sales.total_sales
);


-- =============================================================================
-- 確認 4: 多対多と多対1の組み合わせ・フィルタ
--   年末商戦（3Q）に「年末ギフト」テーマの商品がどの業態で売れたか
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS stores.store_format
  METRICS sales.total_sales, sales.store_count, avg_bottle_price
  WHERE themes.theme_name = '年末ギフト' AND dates.fiscal_quarter = '3Q'
)
ORDER BY total_sales DESC;

-- テーマ × 業態（各テーマの中で業態別に見る）
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS themes.theme_name, stores.store_format
  METRICS sales.total_sales
  WHERE themes.theme_group = '飲用シーン' AND dates.fiscal_quarter = '3Q'
)
ORDER BY theme_name, total_sales DESC;

-- =============================================================================
-- 確認 5: ディメンションだけのクエリは「一緒に現れる組み合わせ」を返す
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS themes.theme_name, products.item_name
  WHERE products.is_japanese_brand
)
ORDER BY item_name, theme_name
LIMIT 15;

-- =============================================================================
-- 確認 6: 多対多のディメンションと、別の多対1のディメンション（メーカー）を組み合わせる
--   「日本ブランド特集」テーマの商品を、メーカー別に見る
-- =============================================================================
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS themes.theme_name, vendors.vendor_name
  METRICS sales.total_sales, sales.store_count
  WHERE themes.theme_name = '日本ブランド特集'
)
ORDER BY total_sales DESC
LIMIT 5;

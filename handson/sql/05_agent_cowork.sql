-- =============================================================================
-- 05_agent_cowork.sql  Step 5: Cortex Agent を作り、CoWork から SV を使う
--
-- 流れ
--   5-1. Cortex Analyst ツール（= SV）を持つエージェントを作る
--   5-2. SQL（DATA_AGENT_RUN）で質問し、エージェントが実行した SQL を確かめる
--   5-3. SV のメトリクスにない「配荷率」を聞き、分母が社内の定義と食い違うことを確かめる
--   5-4. SV のカスタム指示に指標の定義を書き足し、検証済みクエリ（VQR）を1件加えて、もう一度聞く
--   5-5. 多対多（販促テーマ）と、データにない質問を聞く
--   5-6. CoWork から同じエージェントに質問する
-- 押さえること
--   ・エージェントは SV の定義（説明・メトリクス・リレーションシップ・カスタム指示）を読み、
--     論理テーブルに対する SQL を自分で書く。その SQL は物理テーブルの SQL に展開されて実行される
--   ・SEMANTIC_VIEW() 句のクエリは実行できない（SQL_ARBITRARY_BLOCKED）。マテリアライゼーションも使われない
--   ・SV のメトリクスにない指標は、エージェントが式を自分で決める → カスタム指示と VQR で定義を伝える
--   ・多対多のリレーションシップは many_to_one として渡る。重複除去はエージェントの SQL 次第
--   ・PRIVATE のファクトも SV の定義としてエージェントに渡る（PRIVATE はセキュリティ機能ではない）
--   ・エージェントの回答は毎回少しずつ変わる。数値は SV に直接聞いた結果と照らし合わせる
-- 前提: アカウントのクロスリージョン推論が有効（CORTEX_ENABLED_CROSS_REGION）
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- 5-1. エージェントを作る
--   ・orchestration: auto … モデルは Snowflake に任せる（モデルが変わっても動き続ける）
--   ・tool の description … どんな質問にこのツールを使うかを書く（ツール選択の手がかり）
--   ・tool_resources のキーは tool の name と完全に一致させる
--   ・execution_environment の warehouse で SQL が実行される
-- -----------------------------------------------------------------------------
CREATE OR REPLACE AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT
  COMMENT = 'ハンズオン用: アイオワ州の酒類発注データ（SV_LIQUOR_SALES）に答えるエージェント'
  PROFILE = '{"display_name": "酒類販売アナリスト（ハンズオン）"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto

  instructions:
    orchestration: >
      販売金額・本数・配荷店舗数・SKU 数・メーカー・カテゴリ・店舗業態・販促テーマに関する質問には、
      必ず Liquor_Sales_Analyst ツールを使う。データにない項目（消費者属性・来店客数・小売店の利益）は
      推測せず、データに含まれないと答える。
    response: >
      日本語で簡潔に答える。最初に結論を1〜2文で書き、その後に表を示す。
      金額は USD で、千の位にカンマを付ける。比率はパーセント表示にする。
      集計の前提（期間・絞り込み条件・重複の扱い）を最後に1行で書く。
    sample_questions:
      - question: "年末商戦（3Q）の大分類別の販売金額と配荷店舗数は？"
      - question: "ウイスキーの中でメーカー別のシェア上位5社は？"
      - question: "販促テーマ別の販売金額を教えて"
      - question: "日本ブランドの商品はどの業態でよく売れている？"
      - question: "業態別に、1店舗あたりの平均取扱SKU数を比べて"

  tools:
    - tool_spec:
        type: "cortex_analyst_text_to_sql"
        name: "Liquor_Sales_Analyst"
        description: >
          アイオワ州の酒類小売店から州への発注明細（2025年1〜12月、金額は USD）を分析する。
          カテゴリ（大分類）・メーカー・店舗（チェーン・業態）・商品（日本ブランド・容量帯）・
          販促テーマ（飲用シーン・売場企画）・日本の年度と四半期で、販売金額・本数・配荷店舗数・
          SKU 数・シェア・配荷率・品揃え数を集計できる。

  tool_resources:
    Liquor_Sales_Analyst:
      semantic_view: "LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES"
      execution_environment:
        type: "warehouse"
        warehouse: "COMPUTE_WH"
  $$;

DESCRIBE AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT;

-- -----------------------------------------------------------------------------
-- 5-2. SQL から質問する（DATA_AGENT_RUN）
--   応答の content 配列に、ツールの呼び出し（tool_use）と回答（text）が順に入る
--   ・Liquor_Sales_Analyst … SV の定義を読み込む
--   ・system_execute_sql  … エージェントが書いた SQL（論理テーブル名 __sales など）を実行する
--   期待値: ウイスキー 39,054,988.28 USD / 2,085 店（Step 2 の結果と同じ）
-- -----------------------------------------------------------------------------
WITH r AS (
  SELECT TRY_PARSE_JSON(SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
    'LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT',
    $${"messages": [{"role": "user", "content": [{"type": "text", "text": "年末商戦（3Q）の大分類別の販売金額と配荷店舗数は？"}]}]}$$,
    TRUE)) AS resp
)
SELECT c.index                                  AS step,
       c.value:type::STRING                     AS type,
       c.value:tool_use:name::STRING            AS tool,
       c.value:tool_use:input:sql::STRING       AS agent_sql,
       c.value:text::STRING                     AS answer_text
FROM r, LATERAL FLATTEN(input => r.resp:content) c
WHERE c.value:type::STRING IN ('tool_use', 'text')
ORDER BY step;

-- -----------------------------------------------------------------------------
-- 5-3. 定義の食い違いを確かめる: 「配荷率」
--   社内の定義: 配荷率 = 条件に合う発注のあった店舗数 ÷ 年間の全 2,243 店（分母は絞り込まない）
--   通常のメトリクスは WHERE で絞った後のデータで計算されるため、この分母をそのままは定義できない。
--   そのため配荷率は SV のメトリクスに入れていない → エージェントは分母を自分で決めてしまうことがある
--   （検証環境での例: 分母を「3Q に発注があった 2,094 店」にして、ディアジオ 96.8% と回答）
-- -----------------------------------------------------------------------------
-- 正解（ディアジオ・アメリカズ 0.9037）: SEMANTIC_VIEW() の結果を CTE にして、分母を外側の SQL で割る
WITH by_vendor AS (
  SELECT * FROM SEMANTIC_VIEW(
    LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
    DIMENSIONS vendors.vendor_name
    METRICS sales.store_count
    WHERE categories.major_category = 'ウイスキー' AND dates.fiscal_quarter = '3Q'
  )
),
all_stores AS (
  SELECT store_count AS all_store_count FROM SEMANTIC_VIEW(
    LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
    METRICS sales.store_count
  )
)
SELECT v.vendor_name, v.store_count, a.all_store_count,
       ROUND(v.store_count / a.all_store_count, 4) AS distribution_rate
FROM by_vendor v CROSS JOIN all_stores a
ORDER BY distribution_rate DESC
LIMIT 5;

-- エージェントに聞く（分母が 2,243 店になっているかを agent_sql と answer_text で確かめる）
WITH r AS (
  SELECT TRY_PARSE_JSON(SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
    'LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT',
    $${"messages": [{"role": "user", "content": [{"type": "text", "text": "年末商戦（3Q）のウイスキーで、メーカー別の配荷率の上位5社は？"}]}]}$$,
    TRUE)) AS resp
)
SELECT c.index                                  AS step,
       c.value:type::STRING                     AS type,
       c.value:tool_use:name::STRING            AS tool,
       c.value:tool_use:input:sql::STRING       AS agent_sql,
       c.value:text::STRING                     AS answer_text
FROM r, LATERAL FLATTEN(input => r.resp:content) c
WHERE c.value:type::STRING IN ('tool_use', 'text')
ORDER BY step;

-- -----------------------------------------------------------------------------
-- 5-4. SV を直す: カスタム指示に指標の定義を書き足し、検証済みクエリ（VQR）を1件加える
--   ・AI_SQL_GENERATION … SV のメトリクスで表せない指標（配荷率・シェア・品揃え数）の意味を文章で伝える
--   ・AI_VERIFIED_QUERIES … 「メーカー別の配荷率は？」の正解 SQL。似た質問の SQL がこれに寄る
--     VQR の SQL は論理テーブル名（sales, vendors）と論理列名で書く
--   変更は CREATE OR ALTER で行う（★Step 5 の行が変更点。句の順序は
--   AI_SQL_GENERATION → AI_QUESTION_CATEGORIZATION → AI_VERIFIED_QUERIES → MAX_STALENESS）
-- -----------------------------------------------------------------------------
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

  -- ★Step 5: SV のメトリクスで表せない指標（配荷率・シェア・品揃え数）と、テーマの二重計上の注意を文章で書く
  AI_SQL_GENERATION '金額はすべて米ドル（USD）で、円には換算しない。年度は日本式の4月始まり（fiscal_year）を使う。データは2025年1月1日〜12月31日のみで、「今年度」は2025年度（2025年4月〜12月分のみ存在）を指す。「年末商戦」は fiscal_quarter = 3Q（10〜12月）を指す。返品は指定がなければ含めた純額で集計する。金額は小数点以下2桁に丸める。指標の定義: 「配荷率」= 条件に合う発注のあった店舗数 ÷ 年間で発注実績のある全店舗数。分母は期間・カテゴリ・業態などで絞り込まない sales 全体の COUNT(DISTINCT store_no) とする。「シェア」= 同じ絞り込み条件の中での販売金額の構成比。「品揃え数」= 店舗ごとに COUNT(DISTINCT item_no) を数えてから、その平均をとる。販促テーマ（themes / product_themes）で集計するときは、1つの商品が複数テーマに属するため、テーマグループ単位や全体の合計では同じ明細を二重に数えない。'
  AI_QUESTION_CATEGORIZATION 'このデータは小売店から州への発注記録であり、消費者の年齢・性別、来店客数、小売店の利益は含まれない。これらを尋ねる質問には、データに含まれないため回答できないと伝える。「売上」は販売金額（USD）と解釈する。'
  -- ★Step 5: 検証済みクエリ（VQR）… よく聞かれる質問と、その正解の SQL の組
  AI_VERIFIED_QUERIES (
    vendor_distribution_rate AS (
      QUESTION 'メーカー別の配荷率は？'
      VERIFIED_AT 1796003270
      ONBOARDING_QUESTION TRUE
      SQL 'SELECT v.vendor_name,
                  COUNT(DISTINCT s.store_no) AS store_count,
                  COUNT(DISTINCT s.store_no) / (SELECT COUNT(DISTINCT store_no) FROM sales) AS distribution_rate
             FROM sales AS s
             JOIN vendors AS v ON s.vendor_no = v.vendor_no
            GROUP BY v.vendor_name
            ORDER BY distribution_rate DESC NULLS LAST'
    )
  )
  -- ★Step 4 以降: マテリアライゼーションがあるので MAX_STALENESS を必ず書く（書かないとエラー）
  MAX_STALENESS = '1 hour'
;

-- マテリアライゼーションが残っていることを確認する
SHOW MATERIALIZATIONS IN SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES;

-- もう一度エージェントに聞く（期待値: ディアジオ・アメリカズ 0.9037 = 2,027 ÷ 2,243。5-3 の正解と一致）
WITH r AS (
  SELECT TRY_PARSE_JSON(SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
    'LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT',
    $${"messages": [{"role": "user", "content": [{"type": "text", "text": "年末商戦（3Q）のウイスキーで、メーカー別の配荷率の上位5社は？"}]}]}$$,
    TRUE)) AS resp
)
SELECT c.index                                  AS step,
       c.value:type::STRING                     AS type,
       c.value:tool_use:name::STRING            AS tool,
       c.value:tool_use:input:sql::STRING       AS agent_sql,
       c.value:text::STRING                     AS answer_text
FROM r, LATERAL FLATTEN(input => r.resp:content) c
WHERE c.value:type::STRING IN ('tool_use', 'text')
ORDER BY step;

-- -----------------------------------------------------------------------------
-- 5-5. 多対多と、データにない質問
--   (a) 販促テーマのグループ合計で二重計上していないか
--       期待値: 飲用シーン 384,296,355.34 / 売場企画 171,062,475.29（素の JOIN だと 6.19億 / 1.88億）
-- -----------------------------------------------------------------------------
WITH r AS (
  SELECT TRY_PARSE_JSON(SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
    'LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT',
    $${"messages": [{"role": "user", "content": [{"type": "text", "text": "販促テーマ別の販売金額と、テーマグループ（飲用シーン・売場企画）ごとの合計を教えて"}]}]}$$,
    TRUE)) AS resp
)
SELECT c.index                                  AS step,
       c.value:type::STRING                     AS type,
       c.value:tool_use:name::STRING            AS tool,
       c.value:tool_use:input:sql::STRING       AS agent_sql,
       c.value:text::STRING                     AS answer_text
FROM r, LATERAL FLATTEN(input => r.resp:content) c
WHERE c.value:type::STRING IN ('tool_use', 'text')
ORDER BY step;

--   (b) AI_QUESTION_CATEGORIZATION に書いた「データにない質問」は断られる
WITH r AS (
  SELECT TRY_PARSE_JSON(SNOWFLAKE.CORTEX.DATA_AGENT_RUN(
    'LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT',
    $${"messages": [{"role": "user", "content": [{"type": "text", "text": "来店客の年齢層別の売上を教えて"}]}]}$$,
    TRUE)) AS resp
)
SELECT c.index                                  AS step,
       c.value:type::STRING                     AS type,
       c.value:tool_use:name::STRING            AS tool,
       c.value:tool_use:input:sql::STRING       AS agent_sql,
       c.value:text::STRING                     AS answer_text
FROM r, LATERAL FLATTEN(input => r.resp:content) c
WHERE c.value:type::STRING IN ('tool_use', 'text')
ORDER BY step;

-- -----------------------------------------------------------------------------
-- 5-6. CoWork から質問する（Snowsight の画面操作）
--   1. Snowsight で AI & ML » Agents を開き、「酒類販売アナリスト（ハンズオン）」を選ぶ
--   2. 「Preview in Snowflake CoWork」を選ぶ（CoWork が別タブで開く）
--   3. サンプル質問か、5-2〜5-5 と同じ質問をする
--   4. 回答の詳細（ツールの実行内容）を開き、実行された SQL を確かめる（画面の表記は変わることがある）
--   ※ 講師の検証環境のように CoWork オブジェクト（SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT）がある環境では、
--     オブジェクトに追加していないエージェントは一覧には出ないが、上の直接リンクからは使える。
--     共有環境の CoWork オブジェクトは変更しない。
-- -----------------------------------------------------------------------------

-- -----------------------------------------------------------------------------
-- 参考: 自分専用のトライアルアカウントで、CoWork の一覧に表示する場合（ACCOUNTADMIN）
--   CoWork オブジェクトがまだなければ作り、エージェントを追加して、利用ロールに USAGE を付ける
-- -----------------------------------------------------------------------------
-- SHOW SNOWFLAKE INTELLIGENCES;
-- CREATE SNOWFLAKE INTELLIGENCE IF NOT EXISTS SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT;
-- ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT ADD AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT;
-- GRANT USAGE ON SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT TO ROLE PUBLIC;
-- 利用者が ACCOUNTADMIN 以外の場合は、次の権限も付ける
-- GRANT USAGE ON DATABASE LIQUOR_HANDSON TO ROLE <role>;
-- GRANT USAGE ON SCHEMA LIQUOR_HANDSON.SEMANTIC TO ROLE <role>;
-- GRANT USAGE ON SCHEMA LIQUOR_HANDSON.MART TO ROLE <role>;
-- GRANT SELECT ON ALL TABLES IN SCHEMA LIQUOR_HANDSON.MART TO ROLE <role>;
-- GRANT SELECT ON SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES TO ROLE <role>;
-- GRANT USAGE ON AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT TO ROLE <role>;
-- GRANT USAGE ON WAREHOUSE COMPUTE_WH TO ROLE <role>;
-- クロスリージョン推論が無効なら有効にする（ACCOUNTADMIN のみ）
-- ALTER ACCOUNT SET CORTEX_ENABLED_CROSS_REGION = 'ANY_REGION';

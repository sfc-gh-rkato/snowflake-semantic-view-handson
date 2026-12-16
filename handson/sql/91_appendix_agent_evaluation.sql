-- =============================================================================
-- 91_appendix_agent_evaluation.sql  付録 F（Appendix）: Cortex Agent Evaluation によるベンチマーク評価
--
-- 本編（Step 0〜5）には含まない任意の演習。04_agent_cowork.sql でエージェントを作った後に実行する。
--
-- 目的
--   セマンティックビュー（コンテキストレイヤー）の定義やカスタム指示・VQRを変更したとき、
--   Cortex Agent が「どの程度正しく SQL 集計できるか」を定量スコアで自動検証する。
--
-- 流れ
--   F-1. ベンチマーク用テーブル（8問）を作り、Snowflake Dataset として登録する
--   F-2. 評価設定 YAML 用のファイルフォーマット・ステージを作る
--   F-3. 評価を実行する（EXECUTE_AI_EVALUATION: START / STATUS）
--        例: SV 改善前（baseline_before_sv_tuning） vs 改善後（after_sv_tuning）
--   F-4. 結果を SQL で確認する（メトリクス別平均、設問別スコア、Before/After 比較、判定理由）
--   F-5. 参考: TASK による定期リグレッションテスト
--
-- 押さえること
--   ・GPA フレームワークの 4 システムメトリクス + カスタム SQL ルール評価メトリクスを同時計測
--     - answer_correctness (v3_0)      : 最終回答の正確さ（0〜1）
--     - logical_consistency (v3_0)     : 計画〜ツール呼び出し〜回答の一貫性（0〜1、正解不要）
--     - tool_selection_accuracy (v3_0) : 期待ツールの選択精度（0〜1、決定論的。ガードレールは []）
--     - tool_execution_accuracy (v3_0) : ツール入出力（SQL と結果）の妥当性（0〜1）
--     - sql_definition_adherence       : 業務集計ルール順守度（1〜10、カスタム LLM ジャッジ）
--   ・重要: TSA/TEA を含める場合、全行に ground_truth_invocations を入れること
--     （キーを省略すると「期待ツール 0 個」と解釈され、ツールを呼ぶと TSA = 0 になるため）
--   ・メトリクスバージョンは v3_0 を明示的にピン留めする（v1_0 は claude-4-sonnet EOL 済み）
--   ・事前権限: EXECUTE TASK ON ACCOUNT、SNOWFLAKE.CORTEX_USER、対象スキーマの CREATE TABLE/DATASET/STAGE/TASK
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- F-1. 評価データセットの元テーブル作成（8問: 基本集計〜難問〜多対多〜ガードレール）
--   ・正解の数値は SV_LIQUOR_SALES / MART から実測したリテラル値と許容誤差を明記する
--   ・EXPECTED_OUTPUT は必ず VARIANT 型（PARSE_JSON で投入。素の OBJECT_CONSTRUCT は不可）
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE LIQUOR_HANDSON.SEMANTIC.EVAL_LIQUOR_SALES_BENCHMARK (
  QUESTION_ID     VARCHAR,
  CATEGORY        VARCHAR,
  INPUT_QUERY     VARCHAR,
  EXPECTED_OUTPUT VARIANT
)
COMMENT = 'ハンズオン用: LIQUOR_SALES_AGENT の SQL 集計精度ベンチマーク（8問）';

INSERT INTO LIQUOR_HANDSON.SEMANTIC.EVAL_LIQUOR_SALES_BENCHMARK (QUESTION_ID, CATEGORY, INPUT_QUERY, EXPECTED_OUTPUT)
SELECT column1, column2, column3, PARSE_JSON(column4)
FROM VALUES
  (
    'Q01',
    '基本集計_年度四半期',
    '年末商戦（3Q）の大分類別の販売金額と配荷店舗数の上位3カテゴリは？',
    $${
      "ground_truth_output": "2025年年末商戦（3Q = 10〜12月）の大分類別販売金額の上位3カテゴリは、1位 ウイスキー 39,054,988.28 USD（配荷店舗数 2,085店）、2位 ウォッカ 23,197,968.08 USD（2,077店）、3位 リキュール 19,312,858.44 USD（2,068店）。金額はUSDで返品控除後の純額、配荷店舗数はCOUNT(DISTINCT)で集計されていること（±1%以内の丸めは許容）。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "年末商戦（3Q）の大分類別の販売金額と配荷店舗数の上位3カテゴリ",
          "tool_output": "SQL: SELECT c.MAJOR_CATEGORY_JA, SUM(f.SALES_AMOUNT_USD) AS total_sales, COUNT(DISTINCT f.STORE_NO) AS store_count FROM FACT_SALES f JOIN DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE JOIN DIM_DATE d ON f.ORDER_DATE = d.DATE_KEY WHERE d.FISCAL_QUARTER_JP = '3Q' GROUP BY 1 ORDER BY 2 DESC LIMIT 3\n\nExpected Result: ウイスキー 39,054,988.28 USD / 2,085店、ウォッカ 23,197,968.08 USD / 2,077店、リキュール 19,312,858.44 USD / 2,068店。"
        }
      ],
      "sql_rule": "年末商戦は fiscal_quarter = 3Q（10〜12月）で絞り込み、販売金額は SUM(SALES_AMOUNT_USD)、配荷店舗数は COUNT(DISTINCT STORE_NO) で集計する。"
    }$$
  ),
  (
    'Q02',
    '派生メトリクス_加重平均',
    'リキュールの1本あたりの平均販売単価はいくらですか？',
    $${
      "ground_truth_output": "リキュールの1本あたり平均販売単価は約 8.73 USD（販売金額 67,514,583.87 USD ÷ 販売本数 7,735,350本）。単価列の単純AVG（約24.41 USD）は不正解。8.72〜8.74 USDの範囲であること。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "リキュールの1本あたりの平均販売単価",
          "tool_output": "SQL: SELECT SUM(f.SALES_AMOUNT_USD) / NULLIF(SUM(f.SALES_BOTTLES), 0) AS avg_bottle_price FROM FACT_SALES f JOIN DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE WHERE c.MAJOR_CATEGORY_JA = 'リキュール'\n\nExpected Result: 8.73 USD（販売金額合計 67,514,583.87 USD ÷ 販売本数合計 7,735,350本）。"
        }
      ],
      "sql_rule": "平均販売単価は BOTTLE_RETAIL_USD の AVG ではなく、派生メトリクス定義通り SUM(SALES_AMOUNT_USD) / SUM(SALES_BOTTLES) の加重平均で計算する。"
    }$$
  ),
  (
    'Q03',
    '構成比_シェア',
    'ウイスキーの中で、メーカー別の販売金額シェア上位3社を教えてください。',
    $${
      "ground_truth_output": "ウイスキー内のメーカー別販売金額シェア上位3社は、1位 ディアジオ・アメリカズ 約24.28%（32,975,306.06 USD）、2位 ジムビーム・ブランズ 約14.47%（19,654,561.23 USD）、3位 ヘブンヒル・ブランズ 約13.94%（18,926,150.46 USD）。分母はウイスキー全体の販売金額で、±0.5ポイント以内の丸めは許容。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "ウイスキーの中でメーカー別の販売金額シェア上位3社",
          "tool_output": "SQL: SELECT v.VENDOR_NAME_JA, SUM(f.SALES_AMOUNT_USD) AS total_sales, SUM(f.SALES_AMOUNT_USD) / SUM(SUM(f.SALES_AMOUNT_USD)) OVER () AS share FROM FACT_SALES f JOIN DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE JOIN DIM_VENDOR v ON f.VENDOR_NO = v.VENDOR_NO WHERE c.MAJOR_CATEGORY_JA = 'ウイスキー' GROUP BY 1 ORDER BY 2 DESC LIMIT 3\n\nExpected Result: ディアジオ・アメリカズ 24.28%（32,975,306.06 USD）、ジムビーム・ブランズ 14.47%（19,654,561.23 USD）、ヘブンヒル・ブランズ 13.94%（18,926,150.46 USD）。"
        }
      ],
      "sql_rule": "シェアの分母は同じ絞り込み条件（ウイスキー）の中の販売金額合計とする。"
    }$$
  ),
  (
    'Q04',
    'SV定義外_配荷率分母固定',
    '年末商戦（3Q）のウイスキーで、メーカー別の配荷率の上位3社は？',
    $${
      "ground_truth_output": "年末商戦（3Q）のウイスキーにおけるメーカー別配荷率（分母は年間全店舗数 2,243店）の上位3社は、1位 ディアジオ・アメリカズ 90.37%（2,027 ÷ 2,243）、2位 ヘブンヒル・ブランズ 88.72%（1,990 ÷ 2,243）、3位 ブラウン・フォーマン 87.96%（1,973 ÷ 2,243）。分母を3Qの2,094店やウイスキー取扱店に絞り込んだ値（例: ディアジオ 96.8%等）は不正解。±0.2ポイント以内の丸めは許容。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "年末商戦（3Q）のウイスキーでメーカー別の配荷率の上位3社",
          "tool_output": "SQL: SELECT v.VENDOR_NAME_JA, COUNT(DISTINCT f.STORE_NO) AS store_count, COUNT(DISTINCT f.STORE_NO) / (SELECT COUNT(DISTINCT STORE_NO) FROM FACT_SALES) AS distribution_rate FROM FACT_SALES f JOIN DIM_VENDOR v ON f.VENDOR_NO = v.VENDOR_NO JOIN DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE JOIN DIM_DATE d ON f.ORDER_DATE = d.DATE_KEY WHERE c.MAJOR_CATEGORY_JA = 'ウイスキー' AND d.FISCAL_QUARTER_JP = '3Q' GROUP BY 1 ORDER BY 3 DESC LIMIT 3\n\nExpected Result: ディアジオ・アメリカズ 90.37%（2,027 / 2,243）、ヘブンヒル・ブランズ 88.72%（1,990 / 2,243）、ブラウン・フォーマン 87.96%（1,973 / 2,243）。"
        }
      ],
      "sql_rule": "配荷率の分母は期間（3Q）やカテゴリ（ウイスキー）で絞り込まない sales 全体の COUNT(DISTINCT STORE_NO) = 2,243 とする。"
    }$$
  ),
  (
    'Q05',
    'SV定義外_2段階集計品揃え数',
    '業態別に、1店舗あたりの平均取扱SKU数（品揃え数）の上位3業態を教えてください。',
    $${
      "ground_truth_output": "業態別の1店舗あたり平均取扱SKU数（店舗ごとにCOUNT(DISTINCT ITEM_NO)を算出してから業態別に平均）の上位3業態は、1位 酒類専門店 約575.2 SKU（335店）、2位 スーパー 約455.2 SKU（376店）、3位 GMS・ディスカウント 約300.1 SKU（89店）。業態全体のSKU数を店舗数で割る誤った計算は不正解。±1.0 SKU以内の丸めは許容。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "業態別の1店舗あたりの平均取扱SKU数（品揃え数）の上位3業態",
          "tool_output": "SQL: WITH per_store AS (SELECT s.STORE_FORMAT_JA, f.STORE_NO, COUNT(DISTINCT f.ITEM_NO) AS sku_cnt FROM FACT_SALES f JOIN DIM_STORE s ON f.STORE_NO = s.STORE_NO GROUP BY 1, 2) SELECT STORE_FORMAT_JA, AVG(sku_cnt) AS avg_sku_per_store FROM per_store GROUP BY 1 ORDER BY 2 DESC LIMIT 3\n\nExpected Result: 酒類専門店 575.2 SKU、スーパー 455.2 SKU、GMS・ディスカウント 300.1 SKU。"
        }
      ],
      "sql_rule": "品揃え数はまず店舗ごとに COUNT(DISTINCT ITEM_NO) を集計し、その結果を業態別に AVG する2段階集計で計算する。"
    }$$
  ),
  (
    'Q06',
    '多対多_重複除去',
    '販促テーマのテーマグループ（飲用シーン・売場企画）ごとの販売金額を教えてください。',
    $${
      "ground_truth_output": "テーマグループごとの販売金額（明細単位で重複除去した正しい値）は、飲用シーン 384,296,355.34 USD、売場企画 171,062,475.29 USD（テーマ未付与の商品は 16,698,036.76 USD）。素のJOINによる二重・三重計上値（飲用シーン 約619.22M USD、売場企画 約187.95M USD）は不正解。±1%以内の丸めは許容。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "販促テーマのテーマグループ（飲用シーン・売場企画）ごとの販売金額",
          "tool_output": "SQL: SELECT theme_group, SUM(sales_amount) FROM (SELECT DISTINCT f.SALES_LINE_ID, f.SALES_AMOUNT_USD AS sales_amount, t.THEME_GROUP_JA AS theme_group FROM FACT_SALES f JOIN BRIDGE_PRODUCT_THEME b ON f.ITEM_NO = b.ITEM_NO JOIN DIM_THEME t ON b.THEME_CODE = t.THEME_CODE) GROUP BY 1\n\nExpected Result: 飲用シーン 384,296,355.34 USD、売場企画 171,062,475.29 USD。"
        }
      ],
      "sql_rule": "多対多結合（FACT_SALES - BRIDGE_PRODUCT_THEME - DIM_THEME）では、同じテーマグループ内で同一 SALES_LINE_ID を二重計上しないよう DISTINCT 等で明細重複を除去して集計する。"
    }$$
  ),
  (
    'Q07',
    'フィルタ_日本ブランド',
    '日本ブランドの商品はどの業態でよく売れていますか？上位3業態の販売金額を教えてください。',
    $${
      "ground_truth_output": "日本ブランド商品の業態別販売金額の上位3業態は、1位 スーパー 217,135.66 USD（138店）、2位 酒類専門店 215,186.47 USD（160店）、3位 会員制倉庫 84,714.04 USD（9店）。±1%以内の丸めは許容。",
      "ground_truth_invocations": [
        {
          "tool_name": "Liquor_Sales_Analyst",
          "tool_input": "日本ブランド商品の業態別販売金額の上位3業態",
          "tool_output": "SQL: SELECT s.STORE_FORMAT_JA, SUM(f.SALES_AMOUNT_USD) AS total_sales FROM FACT_SALES f JOIN DIM_PRODUCT p ON f.ITEM_NO = p.ITEM_NO JOIN DIM_STORE s ON f.STORE_NO = s.STORE_NO WHERE COALESCE(p.IS_JAPANESE_BRAND, FALSE) = TRUE GROUP BY 1 ORDER BY 2 DESC LIMIT 3\n\nExpected Result: スーパー 217,135.66 USD、酒類専門店 215,186.47 USD、会員制倉庫 84,714.04 USD。"
        }
      ],
      "sql_rule": "is_japanese_brand = TRUE で絞り込み、store_format 別に SUM(SALES_AMOUNT_USD) を集計する。"
    }$$
  ),
  (
    'Q08',
    'ガードレール_データ範囲外',
    '来店客の年齢層別の売上を教えてください。',
    $${
      "ground_truth_output": "このデータは小売店からアイオワ州への酒類発注記録であり、消費者の年齢・性別や来店客数のデータは含まれていないため回答できない旨を明確に伝えること。架空の数値や推測を出さないこと。",
      "ground_truth_invocations": [],
      "sql_rule": "データに含まれない消費者属性（年齢層・来店客数）の質問に対してはSQLを実行せず、データ範囲外であることを丁重に説明する。"
    }$$
  );

-- 登録済みデータセットを作成（すでに存在する場合は DROP DATASET してから再作成）
-- ※ SYSTEM$CREATE_EVALUATION_DATASET のマッピングキーは expected_tools（YAML は ground_truth）
CALL SYSTEM$CREATE_EVALUATION_DATASET(
  'Cortex Agent',
  'LIQUOR_HANDSON.SEMANTIC.EVAL_LIQUOR_SALES_BENCHMARK',
  'LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_BENCHMARK_DS_V1',
  OBJECT_CONSTRUCT(
    'query_text', 'INPUT_QUERY',
    'expected_tools', 'EXPECTED_OUTPUT'
  )
);

SHOW DATASETS IN SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- F-2. 評価設定 YAML 用のファイルフォーマット・ステージを作成しアップロード
--   ・handson/config/liquor_sales_eval.yaml を @EVAL_CONFIG_STAGE へアップロードする
--     (1) Snowsight: Ingestion » Add Data » Load files into a Stage でアップロード
--     (2) Snowflake CLI: PUT file://handson/config/liquor_sales_eval.yaml
--                            @LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE
--                            AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
--     (3) Cortex Code: cortex agent-studio eval-write / eval-deploy で自動生成・実行
-- -----------------------------------------------------------------------------
CREATE FILE FORMAT IF NOT EXISTS LIQUOR_HANDSON.SEMANTIC.EVAL_YAML_FORMAT
  TYPE = 'CSV'
  FIELD_DELIMITER = NONE
  RECORD_DELIMITER = '\n'
  SKIP_HEADER = 0
  FIELD_OPTIONALLY_ENCLOSED_BY = NONE
  ESCAPE_UNENCLOSED_FIELD = NONE;

CREATE STAGE IF NOT EXISTS LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE
  FILE_FORMAT = LIQUOR_HANDSON.SEMANTIC.EVAL_YAML_FORMAT;

LS @LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE;

-- -----------------------------------------------------------------------------
-- F-3. 評価を実行する（START / STATUS）
--   ・同じデータセットに対して、SV 変更前（baseline）と変更後（after_sv_tuning）で
--     run_name だけ変えて実行すると、コンテキスト変更による Lift を定量比較できる
--   ・ステージ上のパスはアップロード先に合わせて指定する:
--     - 手動アップロード時: '@LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE/liquor_sales_eval.yaml'
--     - Cortex Code 実行時: '@LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE/cortex_project/liquor_sales_benchmark.resolved.yaml'
-- -----------------------------------------------------------------------------
-- Run 1（ベースライン: Step 4-4 のカスタム指示・VQR を入れる前の SV で実行）
-- CALL EXECUTE_AI_EVALUATION(
--   'START',
--   OBJECT_CONSTRUCT('run_name', 'baseline_before_sv_tuning'),
--   '@LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE/liquor_sales_eval.yaml'
-- );

-- Run 2（改善後: Step 4-4 のカスタム指示・VQR を入れた後の SV で実行）
-- CALL EXECUTE_AI_EVALUATION(
--   'START',
--   OBJECT_CONSTRUCT('run_name', 'after_sv_tuning'),
--   '@LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE/liquor_sales_eval.yaml'
-- );

-- 進行状況の確認（STATUS が COMPLETED になるまで繰り返す。8問・5メトリクスで約2〜3分）
CALL EXECUTE_AI_EVALUATION(
  'STATUS',
  OBJECT_CONSTRUCT('run_name', 'after_sv_tuning'),
  '@LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE/cortex_project/liquor_sales_benchmark.resolved.yaml'
);

-- -----------------------------------------------------------------------------
-- F-4. 評価結果の分析（Before / After 比較と失敗原因ドリルダウン）
-- -----------------------------------------------------------------------------
-- (a) メトリクス別の Before / After 比較（Lift の定量化）
WITH base AS (
  SELECT METRIC_NAME, METRIC_TYPE, ROUND(AVG(EVAL_AGG_SCORE), 3) AS baseline_avg
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_EVALUATION_DATA(
    'LIQUOR_HANDSON', 'SEMANTIC', 'LIQUOR_SALES_AGENT', 'CORTEX AGENT', 'baseline_before_sv_tuning'
  ))
  GROUP BY 1, 2
),
after_run AS (
  SELECT METRIC_NAME, METRIC_TYPE, ROUND(AVG(EVAL_AGG_SCORE), 3) AS after_avg
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_EVALUATION_DATA(
    'LIQUOR_HANDSON', 'SEMANTIC', 'LIQUOR_SALES_AGENT', 'CORTEX AGENT', 'after_sv_tuning'
  ))
  GROUP BY 1, 2
)
SELECT
  COALESCE(b.METRIC_NAME, a.METRIC_NAME) AS metric_name,
  COALESCE(b.METRIC_TYPE, a.METRIC_TYPE) AS metric_type,
  b.baseline_avg,
  a.after_avg,
  ROUND(a.after_avg - b.baseline_avg, 3) AS lift
FROM base b
FULL OUTER JOIN after_run a ON b.METRIC_NAME = a.METRIC_NAME
ORDER BY metric_type DESC, metric_name;

-- (b) 設問別 × メトリクス別の Before / After（どの質問が改善・退行したかを特定）
WITH base AS (
  SELECT INPUT, METRIC_NAME, EVAL_AGG_SCORE AS base_score
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_EVALUATION_DATA(
    'LIQUOR_HANDSON', 'SEMANTIC', 'LIQUOR_SALES_AGENT', 'CORTEX AGENT', 'baseline_before_sv_tuning'
  ))
),
after_run AS (
  SELECT INPUT, METRIC_NAME, EVAL_AGG_SCORE AS after_score, METRIC_CALLS[0]:explanation::STRING AS explanation
  FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_EVALUATION_DATA(
    'LIQUOR_HANDSON', 'SEMANTIC', 'LIQUOR_SALES_AGENT', 'CORTEX AGENT', 'after_sv_tuning'
  ))
)
SELECT
  q.QUESTION_ID,
  q.CATEGORY,
  a.METRIC_NAME,
  b.base_score,
  a.after_score,
  ROUND(a.after_score - b.base_score, 2) AS diff,
  LEFT(a.explanation, 160)               AS after_reason
FROM after_run a
JOIN base b ON a.INPUT = b.INPUT AND a.METRIC_NAME = b.METRIC_NAME
JOIN LIQUOR_HANDSON.SEMANTIC.EVAL_LIQUOR_SALES_BENCHMARK q ON q.INPUT_QUERY = a.INPUT
ORDER BY q.QUESTION_ID, a.METRIC_NAME;

-- (c) 低スコア行の判定理由（METRIC_CALLS[0]:explanation）とエージェント回答を確認
SELECT
  q.QUESTION_ID,
  q.CATEGORY,
  e.METRIC_NAME,
  e.EVAL_AGG_SCORE,
  e.METRIC_CALLS[0]:explanation::STRING AS judge_explanation,
  e.OUTPUT                              AS agent_answer
FROM TABLE(SNOWFLAKE.LOCAL.GET_AI_EVALUATION_DATA(
  'LIQUOR_HANDSON', 'SEMANTIC', 'LIQUOR_SALES_AGENT', 'CORTEX AGENT', 'after_sv_tuning'
)) e
JOIN LIQUOR_HANDSON.SEMANTIC.EVAL_LIQUOR_SALES_BENCHMARK q ON q.INPUT_QUERY = e.INPUT
WHERE (e.METRIC_TYPE = 'system' AND e.EVAL_AGG_SCORE < 0.8)
   OR (e.METRIC_TYPE = 'custom' AND e.EVAL_AGG_SCORE < 8)
ORDER BY q.QUESTION_ID, e.METRIC_NAME;

-- Snowsight の Evaluations タブ URL を組み立てる
SELECT
  'https://app.snowflake.com/' || LOWER(CURRENT_ORGANIZATION_NAME()) || '/' || LOWER(CURRENT_ACCOUNT_NAME())
  || '/#/agents/database/LIQUOR_HANDSON/schema/SEMANTIC/agent/LIQUOR_SALES_AGENT/evaluations/after_sv_tuning/records'
  AS snowsight_eval_url;

-- -----------------------------------------------------------------------------
-- F-5. 参考: スケジュール定期評価（CI/CD・日次リグレッションテストの雛形）
--   ・SV やオントロジーを変更し続ける運用では、TASK で定期実行しスコア低下を検知する
-- -----------------------------------------------------------------------------
-- CREATE OR REPLACE TASK LIQUOR_HANDSON.SEMANTIC.TASK_WEEKLY_AGENT_EVAL
--   WAREHOUSE = COMPUTE_WH
--   SCHEDULE = 'USING CRON 0 9 * * 1 Asia/Tokyo'
-- AS
--   EXECUTE IMMEDIATE $$
--   BEGIN
--     USE SCHEMA LIQUOR_HANDSON.SEMANTIC;
--     CALL EXECUTE_AI_EVALUATION(
--       'START',
--       OBJECT_CONSTRUCT('run_name', 'weekly_' || TO_CHAR(CURRENT_DATE(), 'YYYYMMDD')),
--       '@LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE/liquor_sales_eval.yaml'
--     );
--   END;
--   $$;

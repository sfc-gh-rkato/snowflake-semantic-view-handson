-- =============================================================================
-- 99_cleanup.sql  ハンズオンで作ったオブジェクトを削除する
--
-- A. ハンズオンで作ったものだけ削除する（データは残すので、ハンズオンをやり直せる）
--    削除するもの: エージェント、マテリアライゼーション、セマンティックビュー
--    残すもの   : LIQUOR_HANDSON の MART（データ）、LOAD、GIT と API 統合
-- B. すべて削除する（セットアップの前の状態に戻す）。ファイルの末尾のコメントを外して実行する
-- =============================================================================

USE ROLE ACCOUNTADMIN;
USE SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- A. ハンズオンで作ったものを削除する
-- -----------------------------------------------------------------------------

-- CoWork オブジェクトにエージェントを追加した環境（トライアル等）では、先に外す
-- ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT DROP AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT;

DROP AGENT IF EXISTS LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT;

-- 付録 F（91_appendix_agent_evaluation.sql）で作った評価用オブジェクトを削除する（実施していない場合はそのまま飛ばしてよい）
DROP DATASET IF EXISTS LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_BENCHMARK_DS_V1;
DROP TABLE IF EXISTS LIQUOR_HANDSON.SEMANTIC.EVAL_LIQUOR_SALES_BENCHMARK;
DROP STAGE IF EXISTS LIQUOR_HANDSON.SEMANTIC.EVAL_CONFIG_STAGE;
DROP FILE FORMAT IF EXISTS LIQUOR_HANDSON.SEMANTIC.EVAL_YAML_FORMAT;

-- マテリアライゼーションは SV を DROP すると一緒に消えるが、明示的に外しておく
-- （付録 E を実施していない場合はマテリアライゼーションがなくエラーになるので、この行を飛ばす）
ALTER SEMANTIC VIEW LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES DROP MATERIALIZATION mat_month_category_format;

DROP SEMANTIC VIEW IF EXISTS LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES;

SHOW SEMANTIC VIEWS IN SCHEMA LIQUOR_HANDSON.SEMANTIC;
SHOW AGENTS IN SCHEMA LIQUOR_HANDSON.SEMANTIC;

-- -----------------------------------------------------------------------------
-- B. すべて削除する（データベース、Git リポジトリのクローン、API 統合）
--    COMPUTE_WH はトライアルに最初からあるので残す。
--    CORTEX_ENABLED_CROSS_REGION を元に戻す場合は、最後の行のコメントも外す。
-- -----------------------------------------------------------------------------
-- DROP DATABASE IF EXISTS LIQUOR_HANDSON;   -- GIT / LOAD / MART / SEMANTIC をまとめて削除
-- DROP API INTEGRATION IF EXISTS HANDSON_GIT_API;
-- ALTER ACCOUNT UNSET CORTEX_ENABLED_CROSS_REGION;

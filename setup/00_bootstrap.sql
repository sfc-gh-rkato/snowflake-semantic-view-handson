-- =============================================================================
-- 00_bootstrap.sql  ハンズオン環境のセットアップ（受講者が最初に1回だけ実行する）
--
-- 使い方
--   1. Snowsight で SQL ワークシート（または Workspaces の SQL ファイル）を開く
--   2. このファイルの内容をすべて貼り付け、「すべて実行」する（数分）
--   3. 最後に 90_verify.sql の結果（全行 OK）が表示されれば完了
--
-- 作るもの
--   ウェアハウス COMPUTE_WH（なければ作る。X-Small、60秒で自動停止）
--   データベース LIQUOR_HANDSON
--     GIT      : このリポジトリのクローン（HANDSON_REPO）
--     LOAD     : 読み込み用のステージとファイル形式
--     MART     : ハンズオンで使うテーブル（FACT 1、DIM 6、ブリッジ 1）
--     SEMANTIC : ハンズオンで作るセマンティックビューとエージェントの置き場所
--   API 統合 HANDSON_GIT_API（GitHub の公開リポジトリを読むためのもの。認証は不要）
-- =============================================================================

USE ROLE ACCOUNTADMIN;

CREATE WAREHOUSE IF NOT EXISTS COMPUTE_WH
  WAREHOUSE_SIZE = XSMALL
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE;
USE WAREHOUSE COMPUTE_WH;

-- Step 4（Cortex Agent）で、アカウントのリージョンにないモデルを使えるようにする
ALTER ACCOUNT SET CORTEX_ENABLED_CROSS_REGION = 'ANY_REGION';

CREATE DATABASE IF NOT EXISTS LIQUOR_HANDSON;
CREATE SCHEMA IF NOT EXISTS LIQUOR_HANDSON.GIT;

CREATE OR REPLACE API INTEGRATION HANDSON_GIT_API
  API_PROVIDER = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/sfc-gh-rkato/')
  ENABLED = TRUE;

CREATE OR REPLACE GIT REPOSITORY LIQUOR_HANDSON.GIT.HANDSON_REPO
  API_INTEGRATION = HANDSON_GIT_API
  ORIGIN = 'https://github.com/sfc-gh-rkato/snowflake-semantic-view-handson.git';

-- リポジトリの setup/01_setup_all.sql を実行する（テーブル作成、データ読み込み、検証）
EXECUTE IMMEDIATE FROM @LIQUOR_HANDSON.GIT.HANDSON_REPO/branches/main/setup/01_setup_all.sql;

-- =============================================================================
-- （任意）Git リポジトリをワークスペースとして追加する手順
--   ハンズオンのファイルを Snowsight 上で開いて編集・実行したい場合に行う
--
--   1. Snowsight の左メニューから「Projects」>「Workspaces」を開く
--   2. ワークスペース名の横にある「＋」（または「My Workspace」のプルダウン）から
--      「Create Workspace」>「From Git repository」を選ぶ
--   3. 次のとおり入力する
--        Repository URL : https://github.com/sfc-gh-rkato/snowflake-semantic-view-handson.git
--        Workspace name : snowflake-semantic-view-handson（任意）
--        API integration: HANDSON_GIT_API（上で作成したもの）
--        認証           : Public repository（認証不要）
--   4. 「Create」を押す。リポジトリのファイルがワークスペースに読み込まれる
--   5. 左のファイルツリーから各ステップの SQL ファイルを開き、
--      右上のコンテキストで ロール=ACCOUNTADMIN、ウェアハウス=COMPUTE_WH を選んで実行する
-- =============================================================================

-- =============================================================================
-- 10_objects.sql  データベース、スキーマ、ファイル形式、ステージを作る
-- =============================================================================

CREATE DATABASE IF NOT EXISTS LIQUOR_HANDSON;
CREATE SCHEMA IF NOT EXISTS LIQUOR_HANDSON.MART
  COMMENT = 'ハンズオンで使うスタースキーマ（Iowa Liquor Sales 2025 を加工したもの）';
CREATE SCHEMA IF NOT EXISTS LIQUOR_HANDSON.SEMANTIC
  COMMENT = 'ハンズオンで作るセマンティックビューとエージェントの置き場所';
CREATE SCHEMA IF NOT EXISTS LIQUOR_HANDSON.LOAD
  COMMENT = 'データ読み込み用のステージとファイル形式';

-- data/mart/*.csv.gz の形式
--   ヘッダー1行、文字列は " で囲む、NULL は \N（文字列列は "\N"）、gzip 圧縮
CREATE OR REPLACE FILE FORMAT LIQUOR_HANDSON.LOAD.CSV_GZ
  TYPE = CSV
  COMPRESSION = GZIP
  SKIP_HEADER = 1
  FIELD_OPTIONALLY_ENCLOSED_BY = '"'
  NULL_IF = ('\\N')
  EMPTY_FIELD_AS_NULL = FALSE
  ESCAPE_UNENCLOSED_FIELD = NONE
  ERROR_ON_COLUMN_COUNT_MISMATCH = TRUE;

-- Git リポジトリのクローンから COPY FILES でここへコピーし、COPY INTO で読み込む
CREATE OR REPLACE STAGE LIQUOR_HANDSON.LOAD.DATA_STAGE
  FILE_FORMAT = LIQUOR_HANDSON.LOAD.CSV_GZ
  COMMENT = 'data/mart の CSV を置く内部ステージ';

# Snowflake セマンティックビュー ハンズオン

アイオワ州の酒類発注データ（2025年）を使い、Snowflake のセマンティックビュー（SV）を一から作るハンズオンです。約2時間で、次の内容を手を動かして確かめます。

1. 基本の SV を作る
2. Semantic SQL と通常の SQL を比べる
3. 多対多のリレーションシップを追加する
4. Cortex Agent と Snowflake CoWork から SV を使う

付録（Appendix）として、マテリアライゼーションで Semantic SQL を高速化する演習も用意しています。

手順書は [handson/README.md](handson/README.md) です。解説スライドは [handson/20261130_汎用_セマンティックビューハンズオン解説.html](handson/20261130_汎用_セマンティックビューハンズオン解説.html) です（ダウンロードしてブラウザで開きます）。

## 必要なもの

| 項目 | 内容 |
|---|---|
| Snowflake アカウント | トライアルアカウントを想定しています。エディションは Enterprise、リージョンは AWS 東京（ap-northeast-1）を推奨します |
| ロール | ACCOUNTADMIN（API 統合、Git リポジトリ、アカウントのパラメーターを作成・変更するため） |
| ウェアハウス | `COMPUTE_WH`（X-Small）。なければセットアップで作ります |
| 所要時間 | セットアップは数分（データの読み込みを含む。講師の環境での実測は約20秒） |

## はじめかた

### 1. セットアップ SQL を実行する

Snowsight で SQL ワークシートを開き、[setup/00_bootstrap.sql](setup/00_bootstrap.sql) の内容をすべて貼り付けて実行します。

```sql
USE ROLE ACCOUNTADMIN;

CREATE WAREHOUSE IF NOT EXISTS COMPUTE_WH
  WAREHOUSE_SIZE = XSMALL AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;
USE WAREHOUSE COMPUTE_WH;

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

EXECUTE IMMEDIATE FROM @LIQUOR_HANDSON.GIT.HANDSON_REPO/branches/main/setup/01_setup_all.sql;
```

最後の `EXECUTE IMMEDIATE FROM` が、リポジトリの次のファイルを順に実行します。

| ファイル | 内容 |
|---|---|
| [setup/10_objects.sql](setup/10_objects.sql) | スキーマ（MART / SEMANTIC / LOAD）、ファイル形式、ステージ |
| [setup/20_tables.sql](setup/20_tables.sql) | MART の6テーブル（列の説明、主キー、外部キー付き） |
| [setup/30_load.sql](setup/30_load.sql) | リポジトリの CSV をステージにコピーし（`COPY FILES`）、テーブルに読み込む（`COPY INTO`） |
| [setup/40_theme_bridge.sql](setup/40_theme_bridge.sql) | 販促テーマのマスタと、商品とテーマのブリッジを作る |
| [setup/90_verify.sql](setup/90_verify.sql) | 行数、全列のハッシュ、販売金額の合計を期待値と比べる |

### 2. 結果を確かめる

実行結果に次の表が出て、`RESULT` がすべて `OK` ならセットアップは完了です。

| CHECK_ITEM | EXPECTED | RESULT |
|---|---|---|
| FACT_SALES の行数と内容 | 2,490,613 | OK |
| DIM_DATE の行数と内容 | 365 | OK |
| DIM_STORE の行数と内容 | 2,243 | OK |
| DIM_PRODUCT の行数と内容 | 5,048 | OK |
| DIM_CATEGORY の行数と内容 | 44 | OK |
| DIM_VENDOR の行数と内容 | 232 | OK |
| DIM_THEME の行数と内容 | 8 | OK |
| BRIDGE_PRODUCT_THEME の行数と内容 | 9,099 | OK |
| FACT_SALES の販売金額の合計（USD） | 424,814,286.01 | OK |

### 3. 手順書と SQL を Workspaces で開く

1. Snowsight で **Projects » Workspaces** を開き、Workspaces のメニューから **From Git repository** を選びます。
2. **Repository URL** に `https://github.com/sfc-gh-rkato/snowflake-semantic-view-handson` を入力します。
3. **API Integration** で `HANDSON_GIT_API` を選び、認証方法は **Public repository** を選びます。
4. **Create** を選ぶと、`handson/README.md` と `handson/sql/` の SQL を開けます。

あとは [handson/README.md](handson/README.md) の Step 0 から進めます。

## 困ったとき

| 症状 | 対処 |
|---|---|
| `CREATE API INTEGRATION` や `ALTER ACCOUNT` で権限エラーになる | ロールが ACCOUNTADMIN か確かめる（ワークシート右上のロール） |
| `EXECUTE IMMEDIATE FROM` で `File ... not found` になる | `ALTER GIT REPOSITORY LIQUOR_HANDSON.GIT.HANDSON_REPO FETCH;` を実行してから、最後の行だけをもう一度実行する |
| 90_verify に NG がある | 最後の `EXECUTE IMMEDIATE FROM` の行だけをもう一度実行する（テーブルを作り直して読み込み直す） |
| Step 4（Cortex Agent）で AI 機能が使えない | トライアルの種類によっては AI 機能が使えないことがあります。講師に確認してください |

## 後片付け

[handson/sql/99_cleanup.sql](handson/sql/99_cleanup.sql) を実行すると、ハンズオンで作ったオブジェクトを削除します。データベース、Git リポジトリのクローン、API 統合まですべて削除する方法も、同じファイルに書いてあります。

## フォルダ構成

```
snowflake-semantic-view-handson/
  README.md        このファイル
  NOTICE.md        データの出典と改変内容
  setup/           セットアップ SQL（00_bootstrap.sql を貼り付けて実行する）
  data/mart/       ハンズオンで使うデータ（gzip 圧縮の CSV。FACT_SALES は月別の12ファイル）
  handson/         手順書（README.md）、ハンズオンの SQL、解説スライド
```

## データの出典

State of Iowa, "Iowa Liquor Sales, 2025"（CC BY 4.0）<https://catalog.data.gov/dataset/iowa-liquor-sales-2025> を加工して使っています。改変内容は [NOTICE.md](NOTICE.md) を見てください。

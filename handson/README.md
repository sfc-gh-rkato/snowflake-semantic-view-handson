# セマンティックビュー ハンズオン（約2時間）

アイオワ州の酒類発注データ（2025年）を使い、セマンティックビュー（SV）を一から作ります。次の流れで、SV の各要素が「何に効くのか」「どう書くべきか」を手を動かして確かめます。

1. 基本の SV を作る
2. Semantic SQL と通常の SQL を比べる
3. 多対多のリレーションシップを追加する
4. Cortex Agent と CoWork から SV を使う

マテリアライゼーション（Semantic SQL の高速化）は本編から外し、[付録 E](#付録-e-マテリアライゼーションで-semantic-sql-を高速化する15分) の任意の演習にしています。

> 本書の期待値とエラーメッセージは、2026-11-30 に講師の検証環境で実行して確認したものです。Preview 機能は今後動作が変わることがあります。
>
> LOD（Level of Detail、Preview）は、Cortex Agent と CoWork が使わないため（2026-11-30 時点）本編では扱いません。資料は [archive/README_LOD.md](archive/README_LOD.md) に残しています。

---

## 目次

- [前提と準備](#前提と準備)
- [ストーリーと時間割](#ストーリーと時間割)
- [Step 0 導入: SV の構成要素とデータの注意点](#step-0-導入-sv-の構成要素とデータの注意点8分)
- [Step 1 基本の SV を作る](#step-1-基本の-sv-を作る25分)
- [Step 2 Semantic SQL と通常の SQL](#step-2-semantic-sql-と通常の-sql12分)
- [解説 A: Semantic SQL と通常の SQL、どちらが効果的か](#解説-a-semantic-sql-と通常の-sqlどちらが効果的か)
- [Step 3 多対多（商品 × 販促テーマ）](#step-3-多対多商品--販促テーマ15分)
- [Step 4 Cortex Agent と CoWork](#step-4-cortex-agent-と-cowork25分)
- [Step 5 まとめ](#step-5-まとめ5分)
- [付録](#付録)（付録 E: [マテリアライゼーション](#付録-e-マテリアライゼーションで-semantic-sql-を高速化する15分)）
- [出典](#出典)

---

## 前提と準備

| 項目 | 内容 |
|---|---|
| アカウント | トライアルアカウントを想定。エディションは Enterprise、リージョンは AWS 東京（ap-northeast-1）を推奨 |
| データベース | `LIQUOR_HANDSON`（MART に FACT_SALES、DIM 6つ、ブリッジ 1つ。日本語ラベル付き）。セットアップで作る |
| SV とエージェントの置き場所 | `LIQUOR_HANDSON.SEMANTIC` |
| ウェアハウス | `COMPUTE_WH`（X-Small）。なければセットアップで作る |
| ロール | ACCOUNTADMIN（トライアル）。共有環境では SV・エージェントの作成権限があるロール |
| クロスリージョン推論 | Step 4 で必要。セットアップで `ANY_REGION` にする。`SHOW PARAMETERS LIKE 'CORTEX_ENABLED_CROSS_REGION' IN ACCOUNT` で確認できる |

### セットアップ（10分）

事前の準備はいりません。データは GitHub の公開リポジトリから読み込みます。手順の詳細は、リポジトリ直下の [README.md](../README.md) にあります。

1. Snowsight で SQL ワークシートを開き、[../setup/00_bootstrap.sql](../setup/00_bootstrap.sql) をすべて貼り付けて実行する。
2. 最後に表示される検証結果（[../setup/90_verify.sql](../setup/90_verify.sql)）の `RESULT` が、すべて `OK` であることを確かめる。
3. **Projects » Workspaces** で **From Git repository** を選び、リポジトリの URL、API 統合 `HANDSON_GIT_API`、**Public repository** を指定して開く。この手順書と `handson/sql/` の SQL を開ける。

セットアップでは、販促テーマのマスタ（`MART.DIM_THEME`）と、商品とテーマの対応表（`MART.BRIDGE_PRODUCT_THEME`）も作ります（[sql/00_prep_theme_bridge.sql](sql/00_prep_theme_bridge.sql) を自動で実行）。

| ファイル | Step | 内容 |
|---|---|---|
| [../setup/00_bootstrap.sql](../setup/00_bootstrap.sql) | セットアップ | データベース、テーブル、データを用意し、検証する |
| [sql/00_prep_theme_bridge.sql](sql/00_prep_theme_bridge.sql) | セットアップ（自動） | 販促テーマとブリッジテーブルを作る |
| [sql/01_sv_basic.sql](sql/01_sv_basic.sql) | 1 | 基本の SV（`CREATE OR REPLACE`） |
| [sql/02_semantic_sql_vs_sql.sql](sql/02_semantic_sql_vs_sql.sql) | 2 | 同じ問いを3通りで書いて比べる |
| [sql/03_sv_many_to_many.sql](sql/03_sv_many_to_many.sql) | 3 | 多対多を追加する（`CREATE OR ALTER`） |
| [sql/04_agent_cowork.sql](sql/04_agent_cowork.sql) | 4 | エージェントを作り、質問する |
| [sql/90_appendix_sv_materialization.sql](sql/90_appendix_sv_materialization.sql) | 付録 E（任意） | マテリアライゼーションを作り、効果を測る |
| [sql/99_cleanup.sql](sql/99_cleanup.sql) | 後片付け | 作ったオブジェクトを削除する。末尾のコメントを外すと、セットアップしたものもすべて削除する |

各ファイルは上から順に実行できます。Step 3 以降の DDL は SV 全体の定義を含んでいます。追加した行には `★Step N` の印があります。

---

## ストーリーと時間割

> あなたはメーカーのリテール分析担当です。年末商戦に向けて、カテゴリ・メーカー・業態・販促テーマ別の販売金額と配荷を SV に定義し、営業部門が CoWork で質問できるようにします。

| Step | 時間 | 内容 | 学ぶこと |
|---|---|---|---|
| - | 10分 | セットアップ | GitHub の公開リポジトリからデータを読み込む |
| 0 | 8分 | 導入 | SV の構成要素の役割。データの注意点 |
| 1 | 25分 | 基本の SV | 主キー、リレーションシップ、PRIVATE、派生メトリクス、フィルタ、説明、サンプル値、カスタム指示。Semantic Studio での確認 |
| 2 | 12分 | Semantic SQL と通常の SQL | 3通りの書き方、定義のブレ、書けない構文 |
| 3 | 15分 | 多対多 | 二重計上が自動で防がれること。テーマ別の合計は全体の合計と一致しない |
| 4 | 25分 | Cortex Agent と CoWork | エージェントが書く SQL、SV に定義のない指標（配荷率）の食い違いと、その直し方 |
| 5 | 5分 | まとめ | どの要素が、どの使い方で効くか |
| - | 20分 | 質疑・予備 | 各 Step の質問、エージェントへの自由な質問。時間があれば付録 E（マテリアライゼーション、15分） |

開始前にセットアップを済ませておくと、質疑・予備を 30分にできます。

時間が足りない場合は、Step 4 の 4-5 を省略します。

---

## Step 0 導入: SV の構成要素とデータの注意点（8分）

### SV の構成要素

SV は「データの意味」を Snowflake のオブジェクトとして定義したものです。人が書く SQL、BI ツール、AI（Cortex Agent）が、同じ定義を共有します。

```mermaid
flowchart LR
  subgraph SV["SV_LIQUOR_SALES"]
    T["論理テーブル + 主キー"] --> R["リレーションシップ"]
    F["ファクト（行の値）"] --> M["メトリクス（集計の定義）"]
    D["ディメンション（切り口）"]
    I["カスタム指示・VQR"]
  end
  SV --> S1["Semantic SQL（人・BI）"]
  SV --> S2["Cortex Agent / CoWork（AI）"]
```

| 要素 | 何を書くか | 効く場面 | 書き方のコツ |
|---|---|---|---|
| 論理テーブル（TABLES） | 物理テーブルと主キー | JOIN の向きと粒度の判定 | 主キーは必ず書く。主キーで「1行が何か」が決まる |
| リレーションシップ | どの列で結合するか | 自動 JOIN。AI の JOIN 経路 | FACT（多）→ DIM（1）の向きで書き、名前を付ける |
| ファクト（FACTS） | 行レベルの値 | メトリクスの材料 | 利用者に見せない材料は `PRIVATE` にする |
| ディメンション | 集計の切り口 | GROUP BY、WHERE | ビジネスの言葉で `COMMENT` を書く。値が少なければ `SAMPLE_VALUES`、全量なら `IS_ENUM` |
| メトリクス | 集計の式 | 誰が使っても同じ数字になる | `COUNT(DISTINCT)` など、間違えやすい指標ほど定義しておく |
| 派生メトリクス | メトリクス同士の計算 | 単価、比率 | テーブル名を付けずに定義する |
| フィルタ | よく使う条件 | WHERE に名前で書ける | BOOLEAN の式に `LABELS = (FILTER)` を付ける |
| シノニム | 別名 | AI の言葉の対応 | 業界用語・社内用語だけに絞る。自動生成しない |
| カスタム指示 | SQL 生成の方針、質問の分類 | AI | SQL 生成用と質問分類用を混ぜない |
| 検証済みクエリ（VQR） | 質問と正解の SQL の組 | AI | 説明を整えた後に、よく聞かれる質問から足す |
| 多対多（Preview） | ブリッジ、または主キーでない列での関係 | 重複の自動除去 | Step 3 で扱う |
| マテリアライゼーション | 事前集計 | Semantic SQL の高速化 | 付録 E で扱う（任意） |

### データの注意点

- 小売店から州への **発注明細** です。消費者の購買データではありません。
- 金額は **USD** です。
- 期間は **2025年1月1日〜12月31日** です。
- 年度は **日本式の4月始まり** です。2025年1〜3月は 2024年度、2025年4〜12月は 2025年度になります。四半期は 1Q=4〜6月、2Q=7〜9月、3Q=10〜12月（年末商戦）、4Q=1〜3月です。
- 返品は本数・金額がマイナスの明細です（2,400行、−350,356.89 USD）。
- 仕入単価（BOTTLE_COST_USD）は 2025年7月以降にしかありません（明細の 48.7% が NULL）。

---

## Step 1 基本の SV を作る（25分）

**ファイル**: [sql/01_sv_basic.sql](sql/01_sv_basic.sql)

### 目的

スタースキーマ（FACT 1つ、DIM 5つ）を SV として定義し、「どう結合するか」「どう集計するか」を SV に持たせます。

### 操作

1. `CREATE OR REPLACE SEMANTIC VIEW` を実行する。
2. `DESCRIBE SEMANTIC VIEW`、`SHOW SEMANTIC METRICS`、`SHOW SEMANTIC DIMENSIONS` で中身を見る。
3. 確認 2 を実行し、物理テーブルを通常の SQL で集計した合計と、SV のメトリクスの合計が一致することを確かめる。
4. 確認 3・4 を実行する。
5. 確認 5（PRIVATE ファクトの直接参照）のコメントを外して実行し、エラーになることを確かめる。
6. 確認 6 として、作った SV を Snowsight の Semantic Studio で開く（[後述](#semantic-studio-で確認する)）。

### なぜそう書くか

| 書いたもの | 理由 |
|---|---|
| `PRIMARY KEY (SALES_LINE_ID)` など | 主キーがあると、リレーションシップの向き（多対1）と粒度を SV が判定できる |
| `sales_to_stores AS sales (STORE_NO) REFERENCES stores` | JOIN 条件を毎回書かなくてよくなる。名前を付けると後から参照できる |
| `PRIVATE sales.cost_amount` | 仕入金額は粗利率の材料にだけ使い、直接は見せない |
| `sales.exclude_returns LABELS = (FILTER)` | 「返品を除く」を名前で指定できる |
| `products.is_japanese_brand LABELS = (FILTER)` | ディメンションもフィルタにできる。NULL は `COALESCE` で FALSE にそろえる |
| `sales.store_count AS COUNT(DISTINCT sales.STORE_NO)` | 足し算できない指標こそ定義しておく（Step 2 で確認する） |
| `avg_bottle_price`（テーブル名なし） | 派生メトリクス。「販売金額 ÷ 本数」と定義を固定する |
| `SAMPLE_VALUES (...) IS_ENUM` | 業態や四半期のように値が決まっている列。AI はこの中から値を選ぶ |
| `WITH SYNONYMS = ('配荷店舗数', ...)` | 業界用語に限って付ける。ドキュメントでも最小限にするよう推奨されている |
| `AI_SQL_GENERATION` | USD、4月始まりの年度、「年末商戦 = 3Q」、返品の扱い、丸め方を書く |
| `AI_QUESTION_CATEGORIZATION` | 消費者属性や来店客数など、データにない質問を断る |

### 期待値

| 確認 | 期待値 |
|---|---|
| 全体の合計（物理テーブルと SV の2行） | 2行とも販売金額 424,814,286.01 / 本数 30,440,723 / 店舗 2,243 / SKU 5,048 |
| 3Q の大分類 × 業態（1位） | ウイスキー × スーパー 14,822,060.23 |
| 日本ブランド・返品除く（四半期別） | 1Q 121,128.02（245店）/ 2Q 147,373.83（236店）/ 3Q 204,169.31（288店）/ 4Q 128,704.25（239店） |
| PRIVATE ファクトを直接参照 | `invalid identifier 'SALES.COST_AMOUNT'` |
| SV の YAML（Semantic Studio または `SYSTEM$READ_YAML_FROM_SEMANTIC_VIEW`） | `access_modifier: private_access` が2件（cost_amount、amount_with_cost）。`module_custom_instructions` に `sql_generation` と `question_categorization` |

確認 2 はメトリクスだけを指定するので、JOIN は起きません。ここで確かめるのは「メトリクスの定義（`SUM`、`COUNT(DISTINCT)`）が、テーブルを直接集計した値と一致するか」です。ディメンションを付けて JOIN が起きても一致するかは、Step 2 で確かめます。

### Semantic Studio で確認する

Semantic Studio は、Snowsight の Workspaces にある SV の編集画面です。SQL で作った SV を開くと、定義が YAML で表示されます。ここでは編集はせず、DDL の各要素が YAML でどう表現されるかを見ます。

**開き方**（どちらか）

1. Snowsight で **AI & ML » Cortex Analyst** を開き、SV の一覧から `SV_LIQUOR_SALES`（`LIQUOR_HANDSON.SEMANTIC`）を選ぶ。
2. **Workspaces** の CoCo に「SV_LIQUOR_SALES を開いて」と頼む。

SV は YAML ファイル（`.sv.yaml`）として開きます。ワークスペースに `cortex-project.yaml` も自動で作られますが、Semantic Studio が管理するファイルなので触らなくてかまいません。

**見る場所**

| DDL で書いたもの | YAML での表現 |
|---|---|
| `TABLES (... PRIMARY KEY (...))` | `tables` の各要素と `primary_key.columns` |
| `RELATIONSHIPS (sales_to_stores AS ...)` | `relationships`（`left_table` / `right_table` / `relationship_columns`） |
| `PRIVATE sales.cost_amount` | `access_modifier: private_access` |
| `LABELS = (FILTER)` | `labels: [filter]` |
| `SAMPLE_VALUES (...) IS_ENUM` | `sample_values` と `is_enum: true` |
| `WITH SYNONYMS = (...)` | `synonyms` |
| 派生メトリクス（`avg_bottle_price` など） | トップレベルの `metrics` |
| `AI_SQL_GENERATION` / `AI_QUESTION_CATEGORIZATION` | `module_custom_instructions` の `sql_generation` / `question_categorization` |

**注意**

- **Deploy は押しません。** Deploy すると、既存の SV が YAML の内容で置き換わります。他の人が後から変更していても、確認せずに上書きします。付録 E でマテリアライゼーションを作った後に Deploy すると、マテリアライゼーションも消えるおそれがあります（実機では未検証）。
- SV を開いて編集するには、SV を置くスキーマでの CREATE SEMANTIC VIEW、データベースとスキーマの USAGE、使うテーブルの SELECT が必要です。トライアルの ACCOUNTADMIN ならそのまま使えます。
- 画面が使えない場合は、`SELECT SYSTEM$READ_YAML_FROM_SEMANTIC_VIEW('LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES');` で SV の YAML を取り出して、同じ点を確認できます。
- メニュー名と開き方は、Semantic Studio のドキュメント（2026-12-01 時点）に基づきます。YAML のキーは検証環境で `SYSTEM$READ_YAML_FROM_SEMANTIC_VIEW` を実行して確認しました。

### よくある間違い

- `SAMPLE_VALUES` と `IS_ENUM` の順序を逆にする。`SAMPLE_VALUES` が先です。
- シノニムを大量に付ける。トークンを使うだけで、精度はほとんど上がりません。
- `AI_SQL_GENERATION` に「〇〇は断る」と書く。質問の分類は `AI_QUESTION_CATEGORIZATION` に書きます。

---

## Step 2 Semantic SQL と通常の SQL（12分）

**ファイル**: [sql/02_semantic_sql_vs_sql.sql](sql/02_semantic_sql_vs_sql.sql)

### 目的

同じ問い「年末商戦（3Q）の大分類別の販売金額・配荷店舗数・平均単価」を、次の3通りで書いて比べます。

- (A) 通常の SQL（物理テーブルを JOIN）
- (B) `SEMANTIC_VIEW()` 句
- (C) SV に対する標準 SQL（`FROM sv` と `AGG()`）

(B) と (C) を合わせて **Semantic SQL** と呼びます。

Step 1 では、全体の合計が物理テーブルと一致することを確かめました（JOIN なし）。Step 2 では、ディメンションを付けて JOIN が起きても一致するかと、書き方で何が変わるかを見ます。

```sql
-- (B) SEMANTIC_VIEW() 句
SELECT * FROM SEMANTIC_VIEW(
  LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
  DIMENSIONS categories.major_category
  METRICS sales.total_sales, sales.store_count, avg_bottle_price
  WHERE dates.fiscal_quarter = '3Q'
);

-- (C) 標準 SQL
SELECT major_category, AGG(total_sales), AGG(store_count), AGG(avg_bottle_price)
FROM LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
WHERE fiscal_quarter = '3Q'
GROUP BY major_category;
```

### 期待値

| 確認 | 期待値 |
|---|---|
| 3通りの1位 | ウイスキー 39,054,988.28 / 2,085店 / 21.03 USD |
| (A)(B)(C) の突き合わせ（1行のサマリ） | rows_a / rows_b / rows_c = 11 / 11 / 11、diff_a_b = 0、diff_a_c = 0（diff は片方にしかない行の数） |
| 例1: 単価列の AVG と SV の定義 | リキュール 24.41 と 8.73（AVG は前半の NULL を除き、本数の重みも付かない） |
| 例2: メーカー別の配荷店舗数を足すと | 68,038（正しくは 2,243。1店舗が複数メーカーを扱うため） |
| (B) の外側でウィンドウ関数 | 構成比が出る（ウイスキー 0.3356） |
| (C) でウィンドウ関数 | `Unsupported feature 'WINDOW FUNCTIONS'.` |
| (C) で HAVING とアドホック集計 | 使える（`COUNT(DISTINCT chain_name)`） |

---

## 解説 A: Semantic SQL と通常の SQL、どちらが効果的か

| 観点 | 通常の SQL（物理テーブル） | `SEMANTIC_VIEW()` 句 | SV に対する標準 SQL |
|---|---|---|---|
| JOIN と指標の定義 | 毎回自分で書く（人によってずれる） | SV の定義を使う | SV の定義を使う |
| 重複計上の防止（多対多など） | 自分で対処する | 自動 | 自動 |
| 柔軟性 | 最大 | 結果を JOIN・CTE・ウィンドウ関数と組み合わせられる | JOIN・ウィンドウ関数・QUALIFY・PIVOT は書けない。HAVING とアドホック集計は書ける |
| 必要な権限 | ベーステーブルの SELECT | SV の SELECT のみ | SV の SELECT のみ |
| AI が生成する場合 | Cortex Agent はこちら（Step 4） | Cortex Analyst のルーティングモードは、まずこちらを試す（Semantic SQL になるのは全体の約10%） | - |

**結論**

- 定義済みの KPI を使う定型分析、BI、アプリでは **Semantic SQL が効果的** です。定義がそろい、二重計上を防げます。マテリアライゼーション（付録 E）による高速化が効くのも Semantic SQL だけです。
- SV にない加工や、明細の探索では通常の SQL を使います。`SEMANTIC_VIEW()` の結果を CTE にして、通常の SQL と組み合わせることもできます。
- AI の精度は、SQL の書き方よりも **SV の品質（説明・メトリクス・カスタム指示・VQR）** で決まります（Step 4 で確認します）。

---

## Step 3 多対多（商品 × 販促テーマ）（15分）

**ファイル**: [sql/03_sv_many_to_many.sql](sql/03_sv_many_to_many.sql)　※多対多は Preview。`CREATE OR ALTER SEMANTIC VIEW` も Preview

### 目的

1つの商品が複数の販促テーマに属するデータで、素の JOIN だと売上が二重に数えられることを確かめます。そのうえで SV に多対多を定義し、重複が自動で除かれることを確かめます。

| テーマグループ | テーマ（商品数） |
|---|---|
| 飲用シーン | ソーダ割り・ハイボール（1,699）/ カクテルベース（2,359）/ ストレート・ロック（1,308）/ パーティー・ショット（1,439） |
| 売場企画 | 年末ギフト（1,285）/ ミニボトル（527）/ 大容量・徳用（450）/ 日本ブランド特集（32） |

### SV への定義

```sql
TABLES (
  ...
  themes AS LIQUOR_HANDSON.MART.DIM_THEME PRIMARY KEY (THEME_CODE),
  product_themes AS LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME PRIMARY KEY (ITEM_NO, THEME_CODE)
)
RELATIONSHIPS (
  ...
  sales_to_product_themes  AS sales (ITEM_NO)             REFERENCES product_themes (ITEM_NO),
  product_themes_to_themes AS product_themes (THEME_CODE) REFERENCES themes
)
```

多対多を宣言する特別なキーワードはありません。ブリッジの主キーは (ITEM_NO, THEME_CODE) なので、ITEM_NO だけを参照する関係は「主キーでない列への関係」、つまり直接の多対多と判定されます。

**今回の設計にした理由（検証環境で確認）**

| 試した定義 | 結果 |
|---|---|
| sales → products ← product_themes → themes（商品を経由） | `The entities 'THEMES' and 'SALES' are not related.` |
| 上に加えて sales → product_themes も張る | `Unsupported feature 'Multi-path in many-to-many relationship'.` |
| sales → product_themes（直接の多対多）→ themes | 正しく重複が除かれる（採用） |

メトリクスは明細（sales）にあるので、明細から直接ブリッジにつなぎます。

### 期待値

| 確認 | 期待値 |
|---|---|
| 素の JOIN（テーマグループ別） | 飲用シーン 619,217,563.71 / 売場企画 187,954,527.04 |
| SV（重複除去後） | 飲用シーン 384,296,355.34 / 売場企画 171,062,475.29 / テーマなし（NULL）16,698,036.76 |
| 明細 ID で DISTINCT した通常の SQL | SV と一致 |
| テーマ別（例） | カクテルベース 245,820,898.02 / パーティー・ショット 152,623,492.86 / 大容量・徳用 98,485,100.45 |
| テーマ別の合計を足すと | 全体（424,814,286.01）を超える。これは正しい動作 |
| 全体の合計 | テーマのディメンションを入れずに聞くと 424,814,286.01 |

テーマなし（NULL）の行は、テーマが付いていない 433 SKU の売上です。

### よくある間違い

- テーマ別の合計を足して全体とする。全体はテーマを入れずに聞きます。
- 主キーでない列に `PRIMARY KEY` を付けてエラーを回避する。多対1と誤認され、重複が戻ります。
- 多対多の経路をまたぐクエリで `USING` 付きのメトリクスを使う。ドキュメント上はサポート外です（今回の SV では使っていません）。

---

## Step 4 Cortex Agent と CoWork（25分）

**ファイル**: [sql/04_agent_cowork.sql](sql/04_agent_cowork.sql)

### 目的

SV を Cortex Analyst ツールとして持つエージェントを作り、SQL と CoWork から質問します。エージェントが SV のどの情報を使い、どんな SQL を書くかを確かめます。

### 4-1. エージェントを作る

```sql
CREATE OR REPLACE AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT
  PROFILE = '{"display_name": "酒類販売アナリスト（ハンズオン）"}'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto
  instructions:
    orchestration: > ...（どの質問に Analyst ツールを使うか）
    response: > ...（日本語、結論から、集計の前提を1行で）
    sample_questions: ...（5件）
  tools:
    - tool_spec:
        type: "cortex_analyst_text_to_sql"
        name: "Liquor_Sales_Analyst"
        description: > ...（このツールで答えられる範囲）
  tool_resources:
    Liquor_Sales_Analyst:
      semantic_view: "LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES"
      execution_environment: { type: "warehouse", warehouse: "COMPUTE_WH" }
  $$;
```

- `orchestration: auto` にすると、モデルは Snowflake が選びます。
- `tool_resources` のキーは、ツールの `name` と完全に一致させます。

### 4-2. SQL から質問する

`SNOWFLAKE.CORTEX.DATA_AGENT_RUN` の応答を `FLATTEN` すると、エージェントの手順と回答が取り出せます。

| step | tool | 内容 |
|---|---|---|
| 0 | Liquor_Sales_Analyst | SV の定義を読み込む |
| 2 | system_execute_sql | エージェントが書いた SQL（`FROM __sales s LEFT JOIN __dates d ...`） |
| 5 | (text) | 回答 |

エージェントは論理テーブル名（`__sales` など）で SQL を書きます。実行時には、物理テーブル（`LIQUOR_HANDSON.MART.FACT_SALES`）に対する SQL に展開されます。`SEMANTIC_VIEW()` 句のクエリは実行できません。エージェントに「SEMANTIC_VIEW 句で書いて」と指示すると、`SQL_ARBITRARY_BLOCKED` で拒否され、通常の SQL に書き直されました（検証環境で確認）。

**期待値**: ウイスキー 39,054,988.28 USD / 2,085店（Step 2 と同じ値）

### 4-3. 定義の食い違いを確かめる: 配荷率

社内の定義では、配荷率 = 条件に合う発注のあった店舗数 ÷ 年間の全店舗数（2,243店）です。分母は期間やカテゴリで絞り込みません。通常のメトリクスは WHERE で絞った後のデータで計算されるため、この分母はそのままではメトリクスにできません。そのため、今回の SV には配荷率を入れていません。

質問「年末商戦（3Q）のウイスキーで、メーカー別の配荷率の上位5社は？」の正解は、`SEMANTIC_VIEW()` の結果を CTE にして外側の SQL で割れば出せます。

```sql
WITH by_vendor AS (
  SELECT * FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES
    DIMENSIONS vendors.vendor_name METRICS sales.store_count
    WHERE categories.major_category = 'ウイスキー' AND dates.fiscal_quarter = '3Q')
),
all_stores AS (
  SELECT store_count AS all_store_count
  FROM SEMANTIC_VIEW(LIQUOR_HANDSON.SEMANTIC.SV_LIQUOR_SALES METRICS sales.store_count)
)
SELECT v.vendor_name, v.store_count, ROUND(v.store_count / a.all_store_count, 4) AS distribution_rate
FROM by_vendor v CROSS JOIN all_stores a
ORDER BY distribution_rate DESC LIMIT 5;
```

同じ質問をエージェントにも聞いて比べます。

| 聞き方 | 分母 | ディアジオ・アメリカズ |
|---|---|---|
| 上の SQL（正解） | 年間の全 2,243 店 | 90.37% |
| エージェント（4-4 の修正前、検証環境での例） | 3Q に発注があった 2,094 店 | 96.8% |

SV に定義のない指標は、エージェントが式を自分で決めます。どちらも SQL としては正しいのですが、社内の定義とは違います。

### 4-4. SV を直す: 指標の定義と VQR を足す

`CREATE OR ALTER` で SV に次の2つを足します。

- `AI_SQL_GENERATION` に、指標の定義を文章で追加する（配荷率の分母、シェア、品揃え数、テーマの二重計上）。
- `AI_VERIFIED_QUERIES` に「メーカー別の配荷率は？」の正解 SQL を1件追加する。

```sql
  AI_VERIFIED_QUERIES (
    vendor_distribution_rate AS (
      QUESTION 'メーカー別の配荷率は？'
      VERIFIED_AT 1796003270
      ONBOARDING_QUESTION TRUE
      SQL 'SELECT v.vendor_name,
                  COUNT(DISTINCT s.store_no) AS store_count,
                  COUNT(DISTINCT s.store_no) / (SELECT COUNT(DISTINCT store_no) FROM sales) AS distribution_rate
             FROM sales AS s JOIN vendors AS v ON s.vendor_no = v.vendor_no
            GROUP BY v.vendor_name ORDER BY distribution_rate DESC NULLS LAST'
    )
  )
  -- MAX_STALENESS = '1 hour'   ← 付録 E を実施した後に再実行するときだけコメントを外す
```

もう一度聞くと、エージェントの SQL は VQR と同じ形（分母 `(SELECT COUNT(DISTINCT store_no) FROM __sales)`）になります。回答はディアジオ・アメリカズ 90.4%（2,027 ÷ 2,243）で、4-3 の正解と一致します。

### 4-5. 多対多と、データにない質問

| 質問 | 期待される動き（検証環境での結果） |
|---|---|
| 販促テーマ別の販売金額と、テーマグループごとの合計 | エージェントが自分で DISTINCT して重複を除く。飲用シーン 384,296,355.34 / 売場企画 171,062,475.29 と SV に一致 |
| 来店客の年齢層別の売上 | `AI_QUESTION_CATEGORIZATION` に従い、データにないと断る。代わりに集計できる切り口を提案する |

多対多のリレーションシップは、エージェントには `many_to_one` として渡っていました。今回は重複を正しく除けましたが、それはエージェントが SQL を工夫した結果です。SV の自動重複除去が効いたわけではありません。テーマの二重計上の注意は、カスタム指示にも書いておきます。

### 4-6. CoWork から質問する

1. Snowsight で **AI & ML » Agents** を開き、「酒類販売アナリスト（ハンズオン）」を選ぶ。
2. **Preview in Snowflake CoWork** を選ぶ。
3. サンプル質問か、4-2〜4-5 と同じ質問をする。
4. 回答の詳細（ツールの実行内容）を開き、実行された SQL を確かめる。画面の表記は変わることがあります。

CoWork オブジェクト（`SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT`）がある環境では、オブジェクトに追加していないエージェントは一覧に表示されません。ただし、上の直接リンクからは使えます。**講師の検証環境のような共有環境では CoWork オブジェクトを変更しません。** 自分専用のトライアルアカウントで一覧に表示する手順は [付録 B](#付録-b-トライアルアカウントでの実施) に書いています。

### エージェントに渡る SV の情報（検証環境で応答を確認）

| SV の要素 | エージェントに渡るか |
|---|---|
| テーブル・列の説明（COMMENT） | 渡る |
| メトリクスの式と説明、メトリクスのシノニム | 渡る |
| 派生メトリクス | 渡る（`model_level_metrics`） |
| SAMPLE_VALUES | 渡る |
| リレーションシップ | 渡る。多対多も `many_to_one` として渡る |
| フィルタ | 通常のファクト・ディメンションとして渡る（FILTER のラベルは渡らない） |
| PRIVATE のファクト | 渡る。PRIVATE は SV のクエリで隠すだけで、セキュリティの機能ではない |
| テーブルのシノニム（メーカー等） | 今回の応答には含まれていなかった |
| カスタム指示、VQR | 渡る |

---

## Step 5 まとめ（5分）

### どの要素が、どの使い方で効くか

| 要素 | Semantic SQL（人・BI） | Cortex Agent / CoWork |
|---|---|---|
| 主キー・リレーションシップ | 自動 JOIN | JOIN の経路として使う |
| メトリクス・派生メトリクス | 定義どおりに計算 | 定義を参考に SQL を書く |
| COMMENT・SAMPLE_VALUES | - | 精度に最も効く |
| フィルタ | WHERE に名前で書ける | 条件の材料になる |
| PRIVATE | 参照できない | 定義は見える |
| SV のメトリクスにできない指標（配荷率など） | `SEMANTIC_VIEW()` の結果を外側の SQL で計算 | エージェントが式を決める → カスタム指示と VQR で定義を伝える |
| 多対多 | 自動で重複除去 | エージェントの SQL 次第 → カスタム指示で注意を伝える |
| カスタム指示・VQR | - | 効く |

### 本番化チェックリスト

- [ ] すべてのテーブルと列に、ビジネスの言葉で説明が書いてある
- [ ] 社内用語・略語の意味が説明されている
- [ ] 間違えやすい指標（COUNT DISTINCT、比率）がメトリクスとして定義されている
- [ ] よく使う条件がフィルタとして定義されている
- [ ] メトリクスにできない指標（配荷率・シェアなど）の定義が、カスタム指示か VQR で AI に伝わるようにしてある
- [ ] SQL 生成用と質問分類用のカスタム指示を分けて書いている
- [ ] よく聞かれる質問に VQR がある
- [ ] 評価用の質問セット（10問程度）で、AI の回答を SV に直接聞いた値と照合している
- [ ] 多対多の切り口（1つの商品が複数テーマに属するなど）は、エージェントには多対1として渡るため、「テーマ別の合計を足さない・グループ単位で二重に数えない」注意をカスタム指示にも書いている
- [ ] SV を変更したら評価用の質問セットを流し直し、意図しない回答の変化がないかを確かめている

---

## 付録

### 付録 A: 販促テーマを AI_CLASSIFY で付ける

本編では再現性のためにルールでテーマを付けました（[sql/00_prep_theme_bridge.sql](sql/00_prep_theme_bridge.sql)）。商品名からテーマを推定したい場合は、`AI_CLASSIFY` のマルチラベル分類が使えます。ドキュメントの推奨に従い、入力とラベルは英語にしています。

```sql
SELECT
  p.ITEM_NO,
  p.ITEM_NAME_EN,
  AI_CLASSIFY(
    p.ITEM_NAME_EN || ' (' || c.CATEGORY_NAME_EN || ', ' || p.BOTTLE_VOLUME_ML || 'ml)',
    [
      {'label': 'highball', 'description': 'whisky or gin that is usually mixed with soda water'},
      {'label': 'cocktail', 'description': 'spirits or liqueurs commonly used as a cocktail base'},
      {'label': 'straight', 'description': 'premium aged spirits enjoyed neat or on the rocks'},
      {'label': 'party',    'description': 'spirits for shots or parties, typically 750ml or larger'}
    ],
    {'task_description': 'Classify a liquor product into drinking occasions', 'output_mode': 'multi'}
  ):labels AS ai_themes
FROM LIQUOR_HANDSON.MART.DIM_PRODUCT p
JOIN (SELECT ITEM_NO, MODE(CATEGORY_CODE) AS CATEGORY_CODE
        FROM LIQUOR_HANDSON.MART.FACT_SALES GROUP BY ITEM_NO) i ON p.ITEM_NO = i.ITEM_NO
JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON i.CATEGORY_CODE = c.CATEGORY_CODE
LIMIT 20;
```

- コンパイルは確認済みです。全件（5,048商品）を実行する前に、`AI_COUNT_TOKENS` でトークン数を見積もってください。
- 結果の `ai_themes` を `LATERAL FLATTEN` で行に展開すると、ブリッジテーブルになります。

### 付録 B: トライアルアカウントでの実施

1. **トライアルアカウントを作る**。エディションは Enterprise、クラウドとリージョンは AWS 東京（ap-northeast-1）を選びます。
2. **セットアップする**。[前提と準備](#前提と準備)のセットアップを実行します。データベース、ウェアハウス、データ、クロスリージョン推論の設定が、まとめて用意されます。日本語化は済んだデータを読み込むので、AI 関数のクレジットはかかりません。
3. **CoWork の一覧に表示する**（自分専用のアカウントのみ）。
   ```sql
   SHOW SNOWFLAKE INTELLIGENCES;
   CREATE SNOWFLAKE INTELLIGENCE IF NOT EXISTS SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT;
   ALTER SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT ADD AGENT LIQUOR_HANDSON.SEMANTIC.LIQUOR_SALES_AGENT;
   GRANT USAGE ON SNOWFLAKE INTELLIGENCE SNOWFLAKE_INTELLIGENCE_OBJECT_DEFAULT TO ROLE PUBLIC;
   ```
   ACCOUNTADMIN 以外で使う場合は、[sql/04_agent_cowork.sql](sql/04_agent_cowork.sql) の末尾にある GRANT 文も実行します。
4. **後片付け**: [sql/99_cleanup.sql](sql/99_cleanup.sql) を実行します。CoWork オブジェクトにエージェントを追加した場合は、先に `DROP AGENT` で外します。データベースや API 統合まで削除する場合は、ファイル末尾の B のコメントを外します。
5. **AI 機能が使えない場合**: トライアルの種類によっては、Cortex の AI 機能が既定で無効のことがあります（出典の FAQ を参照）。Step 1〜3 と付録 E の SQL は AI 機能を使わないので、そのまま実施できます（Semantic Studio での確認は、AI 機能が有効でないと使えない場合があります）。

### 付録 C: 検証環境で確認したエラーメッセージ一覧

| 場面 | メッセージ |
|---|---|
| PRIVATE ファクトの直接参照 | `invalid identifier 'SALES.COST_AMOUNT'` |
| 標準 SQL でウィンドウ関数 | `Unsupported feature 'WINDOW FUNCTIONS'.` |
| 商品経由の多対多 | `The entities 'THEMES' and 'SALES' are not related.` |
| 多対多の経路が複数 | `Unsupported feature 'Multi-path in many-to-many relationship'.` |
| MAX_STALENESS なしで事前チェック | `MAX_STALENESS must be set on the semantic view before creating materializations.` |
| 事前チェックの引数が定数でない | `argument 0 to function ... needs to be constant` |
| 派生メトリクスの物理化 | `global metrics (derived metrics) are not supported in materializations.` |
| 多対多の先の物理化 | `it is related to metric 'SALES.TOTAL_SALES' only through a many-to-many relationship.` |
| CREATE OR ALTER で MAX_STALENESS なし | `Cannot unset MAX_STALENESS on semantic view while materializations exist.` |
| DROP MATERIALIZATION IF EXISTS | `syntax error ... unexpected 'EXISTS'.` |
| エージェントに SEMANTIC_VIEW 句を書かせる | `SQL_ARBITRARY_BLOCKED: Writing arbitrary SQL is blocked.`（エージェントは通常の SQL に書き直して回答する） |

### 付録 D: 発展

- **Cortex Search サービス**: 商品名のように値の種類が多い文字列の列には、Cortex Search サービスを付けると表記ゆれに強くなります。
- **評価**: 10問程度の評価セットを作り、Cortex Analyst の評価機能で SQL の正確さを測ります。
- **LOD（Preview）**: クエリと違う粒度の計算（シェア、配荷率の分母、店舗規模ランク）を SV に定義できます。Semantic SQL では使えますが、Cortex Agent と CoWork はまだ使いません。対応したら、[archive/README_LOD.md](archive/README_LOD.md) と [archive/03_sv_lod.sql](archive/03_sv_lod.sql) を本編に戻します。

### 付録 E: マテリアライゼーションで Semantic SQL を高速化する（15分）

**ファイル**: [sql/90_appendix_sv_materialization.sql](sql/90_appendix_sv_materialization.sql)　※GA（2026-11-11）

#### 目的

SV のディメンションとメトリクスを事前集計し、Semantic SQL を速くします。使われる条件と使われない条件を、作る前と作った後に関数で確かめます。

本編（Step 0〜5）には含まない任意の演習です。Step 3 の後ならいつでも実施できます（Step 4 の後でもかまいません）。作った後に [sql/03_sv_many_to_many.sql](sql/03_sv_many_to_many.sql) や [sql/04_agent_cowork.sql](sql/04_agent_cowork.sql) の DDL を再実行する場合は、末尾の `MAX_STALENESS` 行のコメントを外します。

#### どこで使われるか

| 使い方 | マテリアライゼーション |
|---|---|
| Semantic SQL（`SEMANTIC_VIEW()` 句、SV に対する標準 SQL） | 自動で使われる |
| 通常の SQL（物理テーブル） | 使われない |
| Cortex Agent / CoWork | 使われない（エージェントは物理テーブルの SQL を実行する） |

#### 操作

1. `ALTER SEMANTIC VIEW ... SET MAX_STALENESS = '1 hour'`。これがないと事前チェックもできません。
2. 作る前のチェック（`SYSTEM$CHECK_HYPOTHETICAL_SEMANTIC_VIEW_MATERIALIZATION_REWRITE`）。
3. `ADD MATERIALIZATION mat_month_category_format`（年月 × 大分類 × 業態、加算できる4メトリクス、`IMMUTABLE WHERE (year_month < '2025-12')`）。
4. `SHOW MATERIALIZATIONS` とリフレッシュ履歴を見る。
5. 作った後のチェック（`SYSTEM$CHECK_SEMANTIC_VIEW_MATERIALIZATION_REWRITE`）。
6. 結果キャッシュを切って、スキャン量と実行計画を比べる。

#### 期待値

| チェック | 結果 | 理由 |
|---|---|---|
| (a) 大分類だけに再集計 | `ELIGIBLE` | SUM は粗い粒度に再集計できる |
| (b) 配荷店舗数を大分類に再集計 | `NON_REAGGREGATABLE_METRIC` | COUNT(DISTINCT) は再集計できない（同じ粒度なら ELIGIBLE） |
| (c) メーカー別 | `MISSING_DIMENSION` | vendor_name を物理化していない |
| (d) 作成後、大分類だけ | `ELIGIBLE` | - |
| (e) 年末商戦を `fiscal_quarter = '3Q'` で絞る | `FILTER_NOT_COVERED` | fiscal_quarter を物理化していない |
| (f) 同じ期間を `year_month BETWEEN '2025-10' AND '2025-12'` で絞る | `ELIGIBLE` | 物理化した列で絞れば使える |
| (g) 標準 SQL | `ELIGIBLE` | 標準 SQL にも効く |
| (h) 派生メトリクス avg_bottle_price | `MISSING_METRIC` | - |

| 項目 | 期待値 |
|---|---|
| 作成時のメッセージ | `FULL refresh mode was selected because: This materialization contains a complex query.`（複数テーブルにまたがるため自動で FULL） |
| 状態 | `ACTIVE`、リフレッシュは約3秒 |
| スキャン量（使う / 使わない） | 18,944 バイト / 41,848,320 バイト（約 1/2,200。2回の実行で同じ値） |
| 所要時間 | どちらも 1秒未満。このデータ量では実行ごとにばらつき、逆転することもあるため、効果はスキャン量で見る |
| 実行計画 | `TableScan LIQUOR_HANDSON.SEMANTIC.MAT_MONTH_CATEGORY_FORMAT` |

#### マテリアライゼーションにできないもの（エラーで確認）

| 対象 | エラー |
|---|---|
| 派生メトリクス | `global metrics (derived metrics) are not supported in materializations.` |
| 多対多の先のディメンション | `it is related to metric 'SALES.TOTAL_SALES' only through a many-to-many relationship.` |

派生メトリクスそのものは含められませんが、材料の `total_sales` と `total_bottles` を物理化しておけば、それらを使うクエリは速くなります。

#### SV の定義を変更するとき（重要）

| 方法 | マテリアライゼーション |
|---|---|
| `CREATE OR REPLACE SEMANTIC VIEW` | すべて消える |
| `CREATE OR ALTER SEMANTIC VIEW`（MAX_STALENESS あり） | 残る。検証環境で確認済み |
| `CREATE OR ALTER SEMANTIC VIEW`（MAX_STALENESS なし） | `Cannot unset MAX_STALENESS on semantic view while materializations exist.` のエラーになる。エラーでも `Partial updates may have been applied` と表示される |
| マテリアライゼーションが使っているメトリクスの式を変える | すぐに使われなくなり、次のリフレッシュで SUSPENDED になる |

`MAX_STALENESS` は DDL の末尾、`AI_QUESTION_CATEGORIZATION`（と `AI_VERIFIED_QUERIES`）の後に書きます。`AI_SQL_GENERATION` より前に書くと構文エラーになりました。

#### 補足

- Cortex Code の `suggest-sv-materializations` スキルを使うと、クエリ履歴からマテリアライゼーションの候補を提案してくれます。
- `IF EXISTS` は使えないため、90_appendix_sv_materialization.sql を再実行するときは先に `DROP MATERIALIZATION` を実行します。

---

## 出典

- [Using SQL commands to create and manage semantic views（多対多、PRIVATE、VQR）](https://docs.snowflake.com/en/user-guide/views-semantic/sql)
- [Querying semantic views（SEMANTIC_VIEW 句、標準 SQL、多対多のクエリ）](https://docs.snowflake.com/en/user-guide/views-semantic/querying)
- [Materializing dimensions and metrics in semantic views](https://docs.snowflake.com/en/user-guide/views-semantic/materializations)
- [Best practices for modeling semantic views](https://docs.snowflake.com/en/user-guide/views-semantic/best-practices-modeling)
- [Defining filters for logical tables in a semantic view](https://docs.snowflake.com/en/user-guide/views-semantic/filters)
- [CREATE SEMANTIC VIEW](https://docs.snowflake.com/en/sql-reference/sql/create-semantic-view)
- [ALTER SEMANTIC VIEW](https://docs.snowflake.com/en/sql-reference/sql/alter-semantic-view)
- [Nov 02, 2026: Level of detail (LOD) expressions in semantic views (Preview)（LOD を本編から外した根拠）](https://docs.snowflake.com/en/release-notes/2026/other/2026-11-02-semantic-views-lod-metrics-preview)
- [Nov 11, 2026: Semantic view materializations (General availability)](https://docs.snowflake.com/en/release-notes/2026/other/2026-11-11-semantic-view-materializations-ga)
- [Nov 13, 2026: Many-to-many relationships in semantic views (Preview)](https://docs.snowflake.com/en/release-notes/2026/other/2026-11-13-semantic-views-many-to-many-preview)
- [Mar 02, 2026: Using standard SQL clauses to query semantic views (General availability)](https://docs.snowflake.com/en/release-notes/2026/other/2026-03-02-semantic-views-standard-sql)
- [May 04, 2026: CREATE OR ALTER SEMANTIC VIEW support (Preview)](https://docs.snowflake.com/en/release-notes/2026/other/2026-05-04-create-or-alter-semantic-view)
- [Apr 13, 2026: Improved SQL generation in Cortex Agents](https://docs.snowflake.com/en/release-notes/2026/other/2026-04-13-cortex-agents-agentic-analyst)
- [Routing Mode for Cortex Analyst](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-analyst/cortex-analyst-routing-mode)
- [Create and manage agents](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-manage)
- [Get started with Cortex Agents](https://docs.snowflake.com/en/user-guide/snowflake-cortex/cortex-agents-get-started)
- [User access and settings for agents（CoWork オブジェクト、直接リンク）](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/deploy-agents)
- [Set up profile routing in Snowflake CoWork](https://docs.snowflake.com/en/user-guide/snowflake-cortex/snowflake-cowork/set-up-cowork-profile-routing)
- [Semantic Studio](https://docs.snowflake.com/en/user-guide/views-semantic/semantic-studio)
- [SYSTEM$READ_YAML_FROM_SEMANTIC_VIEW](https://docs.snowflake.com/en/sql-reference/functions/system_read_yaml_from_semantic_view)
- [Custom instructions in Cortex Analyst](https://docs.snowflake.com/en/user-guide/views-semantic/custom-instructions)
- [9.23 Release notes（PRIVATE のファクトとメトリクス）](https://docs.snowflake.com/en/release-notes/2025/9_23)
- [Jan 12, 2026: Specifying custom instructions in semantic views](https://docs.snowflake.com/en/release-notes/2026/other/2026-01-12-semantic-views-custom-instructions)
- [AI_CLASSIFY](https://docs.snowflake.com/en/sql-reference/functions/ai_classify)
- [EXECUTE IMMEDIATE FROM](https://docs.snowflake.com/en/sql-reference/sql/execute-immediate-from)
- [COPY FILES](https://docs.snowflake.com/en/sql-reference/sql/copy-files)
- [Integrate workspaces with a Git repository](https://docs.snowflake.com/en/user-guide/ui-snowsight/workspaces-git)
- [Cortex features are disabled on Self service trial accounts（Snowflake Community）](https://community.snowflake.com/s/article/Cortex-features-are-disabled-on-Self-service-trial-accounts)
- データ: State of Iowa, "Iowa Liquor Sales, 2025"（CC BY 4.0）<https://catalog.data.gov/dataset/iowa-liquor-sales-2025>

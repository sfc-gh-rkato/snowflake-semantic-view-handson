# LOD（Level of Detail）の資料（本編から除外）

> 2026-11-30 にハンズオン本編から外した資料です。Cortex Agent（と CoWork）が SV の LOD を使わないためです。
>
> - エージェントに渡る SV の定義に、LOD のメトリクスとディメンションは含まれません。
> - 「SEMANTIC_VIEW 句で LOD メトリクスを使って」と指示しても、エージェントの SQL 実行ツールが `SQL_ARBITRARY_BLOCKED` で拒否します（検証環境で確認）。
> - リリースノートにも「Cortex Analyst and Cortex Agents don't use LOD metrics yet.」とあります。
>
> Cortex Agent が LOD に対応したら、本編の Step 3 として戻します。SQL は [03_sv_lod.sql](03_sv_lod.sql) です。本編の [sql/01_sv_basic.sql](../sql/01_sv_basic.sql) の後に単独で実行できます。文中の「Step 4 / 5 / 6」は、除外前の番号（多対多 / マテリアライゼーション / エージェント）です。

## Step 3 LOD を追加する（20分）

**ファイル**: [03_sv_lod.sql](03_sv_lod.sql)　※LOD は Preview。`CREATE OR ALTER SEMANTIC VIEW` も Preview

先に [解説 B: LOD とは](#解説-b-lod-とは) を読んでから実習します。

### 目的

次の4つを LOD で定義し、通常の SQL の等価クエリと値を照合します。

| 定義 | LOD の形 | 業務での意味 |
|---|---|---|
| `vendor_share` | `EXCLUDE (vendor_name)` | カテゴリ内のメーカーシェア |
| `distribution_rate` | `FIXED ()` | 配荷率（分母は常に全 2,243 店） |
| `avg_store_annual_sales` / `avg_sales_per_store` | `FIXED (店舗)` / `INCLUDE (店舗)` | 店舗あたりの売上（WHERE の効き方が違う） |
| `avg_sku_per_store` | `INCLUDE (店舗)` に `COUNT(DISTINCT)` | 品揃え数（店舗ごとの SKU 数の平均） |
| `store_size_tier` | `FIXED (店舗)` のディメンションに CASE | 店舗規模ランク A/B/C |

### 期待値

| 確認 | 期待値 |
|---|---|
| ウイスキー内のメーカーシェア | ディアジオ・アメリカズ 0.2428 / ジムビーム 0.1447 / ヘブンヒル 0.1394。通常の SQL（ウィンドウ関数）と一致 |
| シェアの合計 | 全大分類で 1.000000 |
| 3Q ウイスキーの配荷率 | ディアジオ・アメリカズ 2,027店 ÷ 2,243 = 0.9037 |
| 3Q の全体構成比（FIXED () が分母） | ウイスキー 0.0919（分母は年間の全体） |
| ウイスキーに絞った店舗あたり（スーパー） | FIXED 377,290.85 / INCLUDE 129,346.50 / 中央値 62,411.83 / 品揃え 145.5 SKU |
| ウイスキーに絞った店舗あたり（酒類専門店） | FIXED 342,093.92 / INCLUDE 105,564.94 / 中央値 41,955.11 / 品揃え 170.4 SKU |
| 店舗規模ランクの店舗数 | A 155 / B 644 / C 1,444 |
| 日本ブランドの規模ランク別 | A 496,596.96（140店）/ B 94,461.65（233店）/ C 10,316.80（72店） |

**読み取り**: 大型店（A）の 90%（140/155店）が日本ブランドを扱っていますが、小型店（C）では 5%（72/1,444店）です。規模ランクは「店舗の全カテゴリの年商」で決まるので、日本ブランドに絞ってもランクは変わりません。これが FIXED を使う理由です。

### よくある間違い（すべて検証環境で再現済み）

| やったこと | 結果 |
|---|---|
| EXCLUDE したディメンション（vendor_name）をクエリに入れない | 分母 = 分子になり、常に 1.0 |
| クエリの中で LOD に CASE を重ねる | `Invalid usage of LOD expression ... must appear by itself` |
| LOD のディメンション（store_size_tier）と INCLUDE/EXCLUDE のメトリクスを一緒に使う | `LOD dimension expression 'STORE_SIZE_TIER' cannot be queried together with the INCLUDE DIMENSIONS or EXCLUDE DIMENSIONS LOD expression` |
| LOD の中で物理列（STORE_NO）を直接使う | 使えない。`PRIVATE sales.store_key AS STORE_NO` のようにファクトを定義してから使う |
| テーブル名付きのメトリクス（`sales.xxx`）に LOD を書く | 使えない。LOD のメトリクスはテーブル名を付けずに定義する |

---

## 解説 B: LOD とは

### 1. 粒度（グレイン）

- FACT_SALES の1行は「請求書の1明細」です。
- クエリの粒度は、DIMENSIONS（GROUP BY）に指定した列で決まります。`DIMENSIONS stores.store_format` なら「業態ごとに1行」です。
- 通常のメトリクスは、クエリの粒度で計算されます。

### 2. LOD は「別の粒度で計算して、クエリの粒度に戻す」

一部の計算だけを別の粒度で行います。内側でその粒度の集計をし、外側の集計でクエリの粒度に戻す2段階になります。`AVG(SUM(x) INCLUDE DIMENSIONS (stores.store_no))` のように外側を集約関数で包むのはこのためです。

```mermaid
flowchart LR
  A["明細（1行 = 請求書の明細）"] -->|"内側の集計: SUM を店舗ごとに"| B["店舗ごとの売上"]
  B -->|"外側の集計: AVG を業態ごとに"| C["業態ごとの「店舗あたり売上」"]
```

### 3. 4つの形

| 形 | 計算する粒度 | WHERE の扱い | 定義できる場所 | クエリで参照できる場所 | 典型的な用途 |
|---|---|---|---|---|---|
| `FIXED DIMENSIONS (d)` | d に固定 | 全データで計算してから絞り込む（WHERE の影響を受けない） | FACTS / DIMENSIONS / METRICS | DIMENSIONS / FACTS / METRICS（集約関数の中） | 店舗の年商、店舗規模ランク |
| `FIXED DIMENSIONS ()` | 全体で1つ | 同上 | 同上 | 同上 | 全体合計、全店舗数（配荷率の分母） |
| `INCLUDE DIMENSIONS (d)` | クエリの粒度 + d | 絞り込んでから計算する | FACTS / DIMENSIONS / METRICS | METRICS のみ（集約関数の中） | 店舗あたり平均・中央値、品揃え数 |
| `EXCLUDE DIMENSIONS (d)` | クエリの粒度 − d | 絞り込んでから計算する | 同上 | 同上 | 構成比、シェア |

### 4. 小さな数値例

店舗3つ、業態2つのデータで計算してみます。

| 店舗 | 業態 | ウイスキー | ウォッカ | 店舗の年商 |
|---|---|---|---|---|
| A | スーパー | 300 | 100 | 400 |
| B | スーパー | 100 | 200 | 300 |
| C | 酒類専門店 | 200 | 400 | 600 |

全体の合計は 1,300 です。クエリは「`DIMENSIONS 業態` `WHERE 大分類 = 'ウイスキー'`」とします。

| メトリクス | スーパー | 酒類専門店 | 計算 |
|---|---|---|---|
| 販売金額（通常） | 400 | 200 | ウイスキーのみ: 300+100 / 200 |
| `AVG(店舗の年商)`（FIXED (店舗)） | 350 | 600 | 店舗の年商は WHERE の前に計算: (400+300)/2 / 600 |
| `AVG(SUM INCLUDE (店舗))` | 200 | 200 | 店舗ごとのウイスキー売上: (300+100)/2 / 200 |
| `SUM ÷ AVG(全体合計)`（FIXED ()） | 0.308 | 0.154 | 分母は全体の 1,300 |
| `SUM ÷ AVG(SUM EXCLUDE (業態))` | 0.667 | 0.333 | 分母は業態を外したウイスキーの合計 600 |

### 5. 通常の SQL で書くと

同じ計算を通常の SQL で書くと、店舗単位のサブクエリを2つ作って結合するか、ウィンドウ関数を使います（[03_sv_lod.sql](03_sv_lod.sql) の確認 1 と 3 に並べています）。

```sql
WITH store_annual AS (      -- FIXED (店舗): WHERE の前、全カテゴリ
  SELECT STORE_NO, SUM(SALES_AMOUNT_USD) AS annual_sales
  FROM LIQUOR_HANDSON.MART.FACT_SALES GROUP BY STORE_NO
),
store_whisky AS (           -- INCLUDE (店舗): WHERE の後、ウイスキーのみ
  SELECT f.STORE_NO, s.STORE_FORMAT_JA, SUM(f.SALES_AMOUNT_USD) AS whisky_sales
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.DIM_STORE s    ON f.STORE_NO = s.STORE_NO
  JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
  WHERE c.MAJOR_CATEGORY_JA = 'ウイスキー'
  GROUP BY 1, 2
)
SELECT w.STORE_FORMAT_JA, AVG(a.annual_sales), AVG(w.whisky_sales)
FROM store_whisky w JOIN store_annual a ON w.STORE_NO = a.STORE_NO
GROUP BY 1;
```

LOD を使うと、この「どの粒度で、絞り込みの前か後か」を SV に一度定義するだけで済みます。利用者は `METRICS avg_store_annual_sales, avg_sales_per_store` と書けばよくなります。

### 6. WHERE の効き方に注意

ウイスキーに絞ったとき、スーパーの「店舗あたり売上」は FIXED (店舗) では 377,290.85、INCLUDE (店舗) では 129,346.50 になります。

- FIXED は「店舗の全体の規模」を表します。
- INCLUDE は「絞り込んだ商品の店舗あたり売上」を表します。

どちらが正しいかは、質問の意図で決まります。メトリクスの `COMMENT` に、どちらの意味かを必ず書きます。

### 7. 制約（2026-11-30 時点）

- Preview 機能です。
- Cortex Analyst と Cortex Agents は LOD をまだ使いません。エージェントに渡る SV の定義に、LOD のメトリクスとディメンションは含まれません（Step 6 で確認します）。
- LOD は入れ子にできません。1つの集約関数の中で参照できる LOD は1つだけです。
- クエリの中に LOD 式を直接書けません。SV に定義してから使います。
- 多対多の経路をまたぐクエリでは使えません（Step 4）。
- マテリアライゼーションに含められません（Step 5）。

### 8. 使い分け

| 方法 | 向いている計算 | Semantic SQL | エージェント | マテリアライゼーション |
|---|---|---|---|---|
| 派生メトリクス | 同じ粒度での比（単価 = 金額 ÷ 本数） | 使える | 定義が渡る | 含められない（材料のメトリクスは含められる） |
| LOD | 別の粒度の分母・平均・属性（シェア、配荷率、店舗規模） | 使える | 渡らない | 含められない |
| ウィンドウ関数メトリクス（`PARTITION BY EXCLUDING`） | 並び順に沿った計算（移動平均、前期比） | 使える | 今回は未検証 | 含められない |
| `SEMANTIC_VIEW()` の外側のウィンドウ関数 | その場限りの構成比・順位 | 使える | - | 内側のクエリには効く |

## 他の機能との組み合わせ（検証環境で確認）

| 組み合わせ | 結果 |
|---|---|
| 多対多のテーマ × INCLUDE/EXCLUDE の LOD（vendor_share、avg_sku_per_store） | `The entities 'VENDORS' and 'THEMES' are not related.` などのエラー |
| 多対多のテーマ × FIXED () の LOD（distribution_rate） | 値は返るが、テーマなし（NULL）の行が 0 になるなど正しくない |
| マテリアライゼーションに LOD のメトリクスを含める | `LOD expressions are not supported in materializations.` |
| エージェントに LOD 入りの SV を渡す | エラーにはならず、LOD の要素は渡らない。配荷率はエージェントが分母を自分で決めた（96.8%。LOD では 90.4%） |

## エラーメッセージ

| 場面 | メッセージ |
|---|---|
| クエリ内で LOD に CASE | `Invalid usage of LOD expression ... A reference to an LOD expression must appear by itself in DIMENSIONS or FACTS, or as the sole argument of an aggregate function in METRICS.` |
| LOD ディメンションと INCLUDE/EXCLUDE | `LOD dimension expression 'STORE_SIZE_TIER' cannot be queried together with the INCLUDE DIMENSIONS or EXCLUDE DIMENSIONS LOD expression ...` |
| エージェントに SEMANTIC_VIEW 句を実行させる | `SQL_ARBITRARY_BLOCKED: Writing arbitrary SQL is blocked.` |

## 出典

- [Nov 02, 2026: Level of detail (LOD) expressions in semantic views (Preview)](https://docs.snowflake.com/en/release-notes/2026/other/2026-11-02-semantic-views-lod-metrics-preview)
- [Using SQL commands to create and manage semantic views](https://docs.snowflake.com/en/user-guide/views-semantic/sql)
- [Querying semantic views](https://docs.snowflake.com/en/user-guide/views-semantic/querying)

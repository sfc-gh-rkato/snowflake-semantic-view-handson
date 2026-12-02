-- =============================================================================
-- 00_prep_theme_bridge.sql（セットアップで自動実行。setup/40_theme_bridge.sql から呼ばれる）
-- 多対多リレーションシップ（Step 3）の題材「商品 × 販促テーマ」を作る。
--   MART.DIM_THEME            : 販促テーマのマスタ（1行 = 1テーマ）
--   MART.BRIDGE_PRODUCT_THEME : 商品とテーマの対応（1行 = 1商品 × 1テーマ）
-- 1つの商品は複数のテーマに属し、1つのテーマには複数の商品が属する（多対多）。
-- 同じテーマグループの中でも複数テーマに属する商品があるため、
-- 素の JOIN でテーマグループ別に集計すると売上が二重に数えられる。
-- テーマはルールで付与する（再現性のため。AI_CLASSIFY を使う方法は手順書の付録）。
-- =============================================================================

USE SCHEMA LIQUOR_HANDSON.MART;

-- -----------------------------------------------------------------------------
-- DIM_THEME
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE LIQUOR_HANDSON.MART.DIM_THEME (
  THEME_CODE        VARCHAR NOT NULL COMMENT '販促テーマコード',
  THEME_NAME_JA     VARCHAR          COMMENT '販促テーマ名（日本語）',
  THEME_GROUP_JA    VARCHAR          COMMENT 'テーマグループ（飲用シーン / 売場企画）',
  THEME_SORT        NUMBER(3,0)      COMMENT '表示順',
  THEME_RULE_JA     VARCHAR          COMMENT '付与ルールの説明',
  CONSTRAINT PK_DIM_THEME PRIMARY KEY (THEME_CODE) RELY
)
COMMENT = '販促テーマのマスタ。商品とは BRIDGE_PRODUCT_THEME で多対多につながる'
AS
SELECT * FROM VALUES
  ('SCENE_HIGHBALL', 'ソーダ割り・ハイボール', '飲用シーン', 110, '大分類がウイスキー・ジン'),
  ('SCENE_COCKTAIL', 'カクテルベース',         '飲用シーン', 120, '大分類がウォッカ・ジン・ラム・テキーラ・リキュール'),
  ('SCENE_STRAIGHT', 'ストレート・ロック',     '飲用シーン', 130, '大分類がウイスキー・ブランデー・テキーラで平均単価 30 USD 以上'),
  ('SCENE_PARTY',    'パーティー・ショット',   '飲用シーン', 140, '大分類がテキーラ・ウォッカ・リキュールで容量 750ml 以上'),
  ('PROMO_GIFT',     '年末ギフト',             '売場企画',   210, '大分類が特別パッケージ、または平均単価 50 USD 以上'),
  ('PROMO_MINI',     'ミニボトル',             '売場企画',   220, '容量 200ml 以下'),
  ('PROMO_LARGE',    '大容量・徳用',           '売場企画',   230, '容量 1,750ml 以上'),
  ('PROMO_JAPAN',    '日本ブランド特集',       '売場企画',   240, '日本ブランド（IS_JAPANESE_BRAND = TRUE）')
  AS t(THEME_CODE, THEME_NAME_JA, THEME_GROUP_JA, THEME_SORT, THEME_RULE_JA);

-- -----------------------------------------------------------------------------
-- BRIDGE_PRODUCT_THEME
--   商品の大分類と平均単価は FACT_SALES から求める（DIM_PRODUCT にはカテゴリがないため）。
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME (
  ITEM_NO     VARCHAR NOT NULL COMMENT '商品番号 → DIM_PRODUCT',
  THEME_CODE  VARCHAR NOT NULL COMMENT '販促テーマコード → DIM_THEME',
  CONSTRAINT PK_BRIDGE_PRODUCT_THEME PRIMARY KEY (ITEM_NO, THEME_CODE) RELY,
  CONSTRAINT FK_BRIDGE_PRODUCT FOREIGN KEY (ITEM_NO)    REFERENCES LIQUOR_HANDSON.MART.DIM_PRODUCT (ITEM_NO) RELY,
  CONSTRAINT FK_BRIDGE_THEME   FOREIGN KEY (THEME_CODE) REFERENCES LIQUOR_HANDSON.MART.DIM_THEME (THEME_CODE) RELY
)
COMMENT = '商品と販促テーマの対応表（ブリッジ）。1商品が複数テーマに属する'
AS
WITH item_major AS (
  -- 商品の大分類 = その商品で販売金額が最も大きい大分類（同額なら名前順。毎回同じ結果になるようにする）
  SELECT f.ITEM_NO, c.MAJOR_CATEGORY_JA AS major_category_ja
  FROM LIQUOR_HANDSON.MART.FACT_SALES f
  JOIN LIQUOR_HANDSON.MART.DIM_CATEGORY c ON f.CATEGORY_CODE = c.CATEGORY_CODE
  GROUP BY f.ITEM_NO, c.MAJOR_CATEGORY_JA
  QUALIFY ROW_NUMBER() OVER (PARTITION BY f.ITEM_NO ORDER BY SUM(f.SALES_AMOUNT_USD) DESC, c.MAJOR_CATEGORY_JA) = 1
),
item_price AS (
  SELECT ITEM_NO, DIV0NULL(SUM(SALES_AMOUNT_USD), SUM(SALES_BOTTLES)) AS avg_price_usd
  FROM LIQUOR_HANDSON.MART.FACT_SALES
  GROUP BY ITEM_NO
),
item_profile AS (
  SELECT m.ITEM_NO, m.major_category_ja, p.avg_price_usd
  FROM item_major m
  JOIN item_price p ON m.ITEM_NO = p.ITEM_NO
),
item_attr AS (
  SELECT p.ITEM_NO, i.major_category_ja, i.avg_price_usd, p.BOTTLE_VOLUME_ML, p.IS_JAPANESE_BRAND
  FROM LIQUOR_HANDSON.MART.DIM_PRODUCT p
  JOIN item_profile i ON p.ITEM_NO = i.ITEM_NO
),
assigned AS (
  SELECT ITEM_NO, 'SCENE_HIGHBALL' AS THEME_CODE FROM item_attr
   WHERE major_category_ja IN ('ウイスキー', 'ジン')
  UNION ALL
  SELECT ITEM_NO, 'SCENE_COCKTAIL' FROM item_attr
   WHERE major_category_ja IN ('ウォッカ', 'ジン', 'ラム', 'テキーラ・メスカル', 'リキュール')
  UNION ALL
  SELECT ITEM_NO, 'SCENE_STRAIGHT' FROM item_attr
   WHERE major_category_ja IN ('ウイスキー', 'ブランデー', 'テキーラ・メスカル') AND avg_price_usd >= 30
  UNION ALL
  SELECT ITEM_NO, 'SCENE_PARTY' FROM item_attr
   WHERE major_category_ja IN ('テキーラ・メスカル', 'ウォッカ', 'リキュール') AND BOTTLE_VOLUME_ML >= 750
  UNION ALL
  SELECT ITEM_NO, 'PROMO_GIFT' FROM item_attr
   WHERE major_category_ja = '特別パッケージ' OR avg_price_usd >= 50
  UNION ALL
  SELECT ITEM_NO, 'PROMO_MINI' FROM item_attr
   WHERE BOTTLE_VOLUME_ML <= 200
  UNION ALL
  SELECT ITEM_NO, 'PROMO_LARGE' FROM item_attr
   WHERE BOTTLE_VOLUME_ML >= 1750
  UNION ALL
  SELECT ITEM_NO, 'PROMO_JAPAN' FROM item_attr
   WHERE IS_JAPANESE_BRAND
)
SELECT DISTINCT ITEM_NO, THEME_CODE FROM assigned;

-- -----------------------------------------------------------------------------
-- 確認: テーマごとの商品数と、同じグループで複数テーマに属する商品数
-- -----------------------------------------------------------------------------
SELECT t.THEME_GROUP_JA, t.THEME_NAME_JA, COUNT(*) AS items
FROM LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME b
JOIN LIQUOR_HANDSON.MART.DIM_THEME t ON b.THEME_CODE = t.THEME_CODE
GROUP BY t.THEME_GROUP_JA, t.THEME_NAME_JA, t.THEME_SORT
ORDER BY t.THEME_SORT;

SELECT t.THEME_GROUP_JA,
       COUNT(DISTINCT b.ITEM_NO)                    AS items_in_group,
       COUNT(*) - COUNT(DISTINCT b.ITEM_NO)         AS extra_rows_if_joined
FROM LIQUOR_HANDSON.MART.BRIDGE_PRODUCT_THEME b
JOIN LIQUOR_HANDSON.MART.DIM_THEME t ON b.THEME_CODE = t.THEME_CODE
GROUP BY t.THEME_GROUP_JA
ORDER BY t.THEME_GROUP_JA;

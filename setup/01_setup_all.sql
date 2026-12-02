-- =============================================================================
-- 01_setup_all.sql  セットアップの各ファイルを順に実行する
--   00_bootstrap.sql から EXECUTE IMMEDIATE FROM で呼ばれる。単独でも再実行できる。
--   相対パスは、このファイルがあるフォルダ（setup/）が基準になる。
--   最後の 90_verify.sql の結果が、このファイルの結果として表示される。
-- =============================================================================

EXECUTE IMMEDIATE FROM './10_objects.sql';
EXECUTE IMMEDIATE FROM './20_tables.sql';
EXECUTE IMMEDIATE FROM './30_load.sql';
EXECUTE IMMEDIATE FROM './40_theme_bridge.sql';
EXECUTE IMMEDIATE FROM './90_verify.sql';

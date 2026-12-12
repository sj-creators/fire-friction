/*
 * 世界ランキング設定（Supabase）
 * url と anonKey が空のあいだは、ランキングのボタンも登録欄も表示しません。
 *
 *  url     : Supabase のプロジェクトURL（Project Settings → API → Project URL、例 'https://abcdefgh.supabase.co'）
 *  anonKey : 公開用のキー（Project Settings → API Keys → anon / publishable key）
 *
 * anonKey は公開されても問題ないキーです（ページのソースから誰でも見られます）。
 * 書き込みは supabase/setup.sql の関数 submit_score を通したものだけを受け付け、
 * テーブルを直接読み書きすることはできない設定にしています。
 * service_role（secret）キーは絶対にここに入れないでください。
 */
window.RANK_CONFIG = {
  url: '',
  anonKey: ''
};

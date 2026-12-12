/*
 * 世界ランキング設定（Supabase）
 * url と anonKey が空のあいだは、ランキングのボタンも登録欄も表示しません。
 *
 *  url     : Supabase のプロジェクトURL（Settings → Data API、または画面上部の Connect に表示、例 'https://abcdefgh.supabase.co'）
 *  anonKey : 公開用のキー。Settings → API Keys の Publishable key（sb_publishable_...）、
 *            または Legacy API Keys の anon キー（eyJ...）のどちらでもよい
 *
 * anonKey は公開されても問題ないキーです（ページのソースから誰でも見られます）。
 * 書き込みは supabase/setup.sql の関数 submit_score を通したものだけを受け付け、
 * テーブルを直接読み書きすることはできない設定にしています。
 * service_role（secret）キーは絶対にここに入れないでください。
 */
window.RANK_CONFIG = {
  url: 'https://cbajstadfumwfevioviv.supabase.co',
  anonKey: 'sb_publishable_1YGMRXWFM_cgiqGCj8ktBg_z7tIW0mt'
};

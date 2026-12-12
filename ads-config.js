/*
 * 広告設定（Google AdSense）
 * client が空のあいだは広告スクリプトを読み込まず、広告枠も表示しません。
 * AdSense の審査に通ったら、管理画面の値をここに入れるだけで表示されます。
 *
 *  client : サイト運営者ID（例 'ca-pub-1234567890123456'）
 *  slots  : 広告ユニットのID（AdSense → 広告 → 広告ユニットごと → 作成した「ディスプレイ広告」の data-ad-slot の値）
 *  test   : true にすると data-adtest="on"（審査・開発中の確認用。本番では false）
 *
 * 広告枠の位置だけ確認したいときは、URL の末尾に ?ads=preview を付けて開くと、灰色の仮の枠が出ます。
 * 広告はゲームのプレイ中には出さず、タイトル画面と結果画面だけに出します（誤タップ防止・AdSense ポリシー対策）。
 */
window.ADS_CONFIG = {
  client: '',
  slots: { title: '', result: '' },
  test: false
};

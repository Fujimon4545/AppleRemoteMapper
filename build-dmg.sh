#!/bin/bash
set -euo pipefail # エラーや未定義変数があれば停止します。
ROOT="$(cd "$(dirname "$0")" && pwd)" # Xcodeプロジェクトと素材の場所を取得します。
OUTPUT="${1:-$HOME/Desktop/AppleRemoteMapper-v2.0.dmg}" # DMGの出力先を指定します。
if [[ "$OUTPUT" != /* ]]; then OUTPUT="$PWD/$OUTPUT"; fi # 相対出力先を絶対パスに変換します。
if [[ "$(uname -s)" != Darwin ]]; then echo "Run this script on macOS."; exit 1; fi # macOS以外での実行を防ぎます。
if [[ -e "$OUTPUT" && $# -eq 0 ]]; then OUTPUT="$HOME/Desktop/AppleRemoteMapper-v2.0-$(date +%Y%m%d-%H%M%S).dmg"; fi # 同名DMGがある場合は日時付きの名前を使います。
if [[ -e "$OUTPUT" ]]; then echo "Output already exists: $OUTPUT"; exit 1; fi # 明示した出力先を上書きしません。
test -d "$(dirname "$OUTPUT")" # 出力先の親フォルダがあることを確認します。
test -f "$ROOT/DMG/background.png" # 背景画像のファイルを確認します。
test -f "$ROOT/DMG/layout.applescript" # Finderのレイアウトスクリプトを確認します。
WORK="$(mktemp -d "${TMPDIR:-/tmp}/remote-mapper.XXXXXX")" # スクリプト専用の安全な一時領域を作ります。
WORK="$(cd "$WORK" && pwd -P)" # Finderのパス比較に備えて物理パスに統一します。
MOUNT="" # macOSが実際に割り当てたマウント先を後から取得します。
VOLUME="Apple Remote Mapper 2.0" # Finderに表示されるディスクの名前です。
RW="$WORK/layout.dmg" # 編集可能な作業用DMGの場所です。
ATTACHED=0 # マウント状態を管理します。
cleanup() { # 終了時に作業領域だけを片付けます。
    if [[ "$ATTACHED" -eq 1 ]]; then # まだ作業用DMGがマウントされている場合です。
        if [[ -z "$MOUNT" ]]; then echo "Unmount the image manually before removing: $WORK" >&2; return; fi # 場所を特定できない場合は作業領域を保持します。
        if ! hdiutil detach "$MOUNT"; then echo "Unmount manually before removing: $WORK" >&2; return; fi # 取り外しに失敗した場合は領域を削除しません。
    fi # マウント状態の確認を閉じます。
    rm -rf "$WORK" # このスクリプト専用の作業フォルダを削除します。
} # 後処理関数の定義を終了します。
trap cleanup EXIT # 正常終了・エラー終了のどちらでも後処理を実行します。
xcodebuild -project "$ROOT/AppleRemoteMapper.xcodeproj" -scheme AppleRemoteMapper -configuration Release -derivedDataPath "$WORK/build" build # Release版をビルドします。
APP="$WORK/build/Build/Products/Release/AppleRemoteMapper.app" # 作成したアプリの場所です。
test -d "$APP" # アプリが存在することを確認します。
mkdir -p "$WORK/dmg/.background" # DMGの素材領域を用意します。
ditto "$APP" "$WORK/dmg/AppleRemoteMapper.app" # アプリをリンクや属性を維持してコピーします。
ln -s /Applications "$WORK/dmg/Applications" # Applicationsへのドラッグ用リンクを作ります。
cp "$ROOT/DMG/background.png" "$WORK/dmg/.background/background.png" # 背景画像を隠しフォルダに入れます。
SIZE_MB="$(du -sm "$WORK/dmg" | awk '{print $1+64}')" # Finderの表示設定を書き込むための余裕を確保します。
hdiutil create -volname "$VOLUME" -fs HFS+ -size "${SIZE_MB}m" -srcfolder "$WORK/dmg" -format UDRW "$RW" # 編集可能なHFS+のDMGを作成します。
hdiutil attach "$RW" -readwrite -noverify -noautoopen -plist > "$WORK/attach.plist" # macOS標準の/Volumesへマウントし結果を保存します。
ATTACHED=1 # マウントに成功したことを記録します。
for i in 0 1 2 3 4 5 6 7 8 9; do # マウント情報からボリュームの実際のパスを探します。
    MOUNT="$(/usr/libexec/PlistBuddy -c "Print :system-entities:$i:mount-point" "$WORK/attach.plist" 2>/dev/null || true)" # マウント先がある項目を取得します。
    if [[ -n "$MOUNT" ]]; then break; fi # マウント先が見つかったら検索を終えます。
done # マウント情報の検索を終了します。
test -n "$MOUNT" # マウント先を特定できたことを確認します。
test -d "$MOUNT/AppleRemoteMapper.app" # 作業用DMG内に目的のアプリがあることを確認します。
sleep 5 # macOSのFinderが新しいディスクを認識するまで待機します。
echo "Setting Finder layout. Allow Finder automation if prompted." # Finderの操作許可が必要な場合の案内を表示します。
if ! osascript "$ROOT/DMG/layout.applescript" "$VOLUME" "$MOUNT"; then # Finderで背景やアイコン位置を設定します。
    echo "Finder layout failed. Check System Preferences > Security & Privacy > Privacy > Automation." >&2 # 許可の確認先を案内します。
    exit 1 # レイアウトに失敗した状態でDMGを配布しないようにします。
fi # Finderの自動化を終了します。
for i in 1 2 3 4 5 6 7 8; do if [[ -s "$MOUNT/.DS_Store" ]]; then break; fi; sleep 1; done # Finderの設定ファイルが保存されるまで待ちます。
test -s "$MOUNT/.DS_Store" || { echo "Finder layout was not saved." >&2; exit 1; } # 背景や位置を保存する設定ファイルが存在することを確認します。
/usr/sbin/bless --folder "$MOUNT" --openfolder "$MOUNT" || echo "Note: automatic Finder opening could not be configured." >&2 # 対応環境ではDMGを開くとFinderを自動表示します。
sync # ディスクの書き込みを確定します。
hdiutil detach "$MOUNT" # 編集可能なDMGを安全に取り外します。
ATTACHED=0 # マウント状態を解除します。
FINAL="$WORK/final.dmg" # 検証前の圧縮DMGを一時領域内に作成します。
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$FINAL" # Finderの表示設定を保持したまま圧縮します。
hdiutil verify "$FINAL" # 作成したDMGの整合性を検査します。
if [[ -e "$OUTPUT" ]]; then echo "Output already exists: $OUTPUT" >&2; exit 1; fi # 処理中に同名ファイルが作られていないか確認します。
mv -n "$FINAL" "$OUTPUT" # 検証に成功したDMGを上書きせず出力先へ移動します。
test ! -e "$FINAL" # 同名ファイルのため移動が失敗していないか確認します。
echo "Created: $OUTPUT" # 完成したDMGの場所を表示します。

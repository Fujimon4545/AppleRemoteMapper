on run argv -- DMGの表示設定を開始します。
    set mountPath to item 2 of argv -- マウント先を取得します。
    set targetFolder to (POSIX file mountPath) as alias -- 実際のフォルダを取得します。
    set backgroundFile to (POSIX file (mountPath & "/.background/background.png")) as alias -- 背景画像を取得します。
    tell application "Finder" -- Finderを操作します。
        activate -- Finderを前面に表示します。
        set targetWindow to make new Finder window to targetFolder -- DMGを直接開きます。
        set target of targetWindow to targetFolder -- 表示先を指定します。
        delay 2 -- ウィンドウの表示を待ちます。
        set current view of targetWindow to icon view -- アイコン表示にします。
        set toolbar visible of targetWindow to false -- ツールバーを隠します。
        set statusbar visible of targetWindow to false -- ステータスバーを隠します。
        set bounds of targetWindow to {100, 100, 740, 500} -- ウィンドウサイズを設定します。
        set layoutOptions to icon view options of targetWindow -- 表示設定を取得します。
        set arrangement of layoutOptions to not arranged -- 自動整列を解除します。
        set icon size of layoutOptions to 112 -- アイコンサイズを設定します。
        set text size of layoutOptions to 12 -- 文字サイズを設定します。
        set background picture of layoutOptions to backgroundFile -- 背景を設定します。
        set position of item "AppleRemoteMapper.app" of targetWindow to {160, 195} -- アプリを左に配置します。
        set position of item "Applications" of targetWindow to {480, 195} -- Applicationsを右に配置します。
        delay 3 -- 表示設定の反映を待ちます。
        close targetWindow -- 設定を保存します。
        delay 3 -- ディスクへの書き込みを待ちます。
    end tell -- Finderの操作を終了します。
end run -- スクリプトを終了します。

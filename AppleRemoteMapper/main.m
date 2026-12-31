#import <Cocoa/Cocoa.h> // macOSのGUIを使います。
#import <IOKit/IOKitLib.h> // 内蔵赤外線受信機を検索します。
#import <IOKit/hid/IOHIDLib.h> // HID入力を受け取ります。
#import <IOKit/hid/IOHIDKeys.h> // HID機器の識別キーを使います。
#import <IOKit/hid/IOHIDUsageTables.h> // HIDボタンの用途定義を使います。
#import <ApplicationServices/ApplicationServices.h> // キーボードイベントを生成します。
#import <Carbon/Carbon.h> // macOSの仮想キーコードを使います。
#import <IOKit/hidsystem/ev_keymap.h> // macOS標準の音量・メディアキーの番号を使います。

static NSInteger const ButtonCount = 6; // A1156のボタン数です。
static NSInteger const DisabledCode = -1; // 無効設定を示す保存用コードです。
static NSInteger const StandardCode = -2; // 標準動作を示す保存用コードです。
static NSInteger const EjectCode = -3; // CD/DVDの取り出しを示す保存用コードです。
static NSString * const MappingKey = @"RemoteKeyMappingsV1"; // キー設定の保存名です。
static NSString * const LearningKey = @"RemoteLearnedUsageV1"; // 学習した信号の保存名です。
static NSString * const LanguageKey = @"RemoteLanguageV1"; // 日本語・英語設定を保存します。
static NSString * const AutoStartKey = @"RemoteAutoStartV1"; // 起動時の自動変換設定を保存します。
static NSString * const AgentLabel = @"jp.fujimon.AppleRemoteMapper.login"; // このアプリ専用のログイン起動識別子です。
static BOOL EnglishUI = NO; // 初期状態では日本語を使います。
static NSString *T(NSString *ja, NSString *en) { return EnglishUI ? en : ja; } // 選択された言語の文字列を返します。

static NSImage *A1156StatusIcon(BOOL running, BOOL pending) { // A1156のメニューバー用テンプレート画像を作成します。
    NSImage *icon=[NSImage imageWithSize:NSMakeSize(18,18) flipped:NO drawingHandler:^BOOL(NSRect dstRect) { // Retinaでも鮮明なベクター画像を描きます。
        [[NSColor blackColor] setStroke]; // メニューバーで自動的に明暗が切り替わる基本色です。
        [[NSColor blackColor] setFill]; // ボタンと状態マークの基本色です。
        NSBezierPath *body=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(3.5,1,8,16) xRadius:1.8 yRadius:1.8]; // A1156の白い細長い本体を輪郭で表します。
        body.lineWidth=1.2; // 小さな表示でも輪郭が読める太さです。
        [body stroke]; // リモコン本体の輪郭を描きます。
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(4.5,15,6,1.4) xRadius:0.6 yRadius:0.6] fill]; // 赤外線送信窓を描きます。
        NSBezierPath *wheel=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(4.9,8.6,5.2,5.2)]; // A1156の円形操作リングを描きます。
        wheel.lineWidth=0.9; // 操作リングの線幅を指定します。
        [wheel stroke]; // 円形リングを描きます。
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.6,10.3,1.8,1.8)] fill]; // 中央の再生ボタンを描きます。
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(5.5,6,4,1.5) xRadius:0.75 yRadius:0.75] fill]; // 独立したMENUボタンを描きます。
        if (pending) { // アクセシビリティ許可を待っている場合です。
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(14,5.5,1.5,5) xRadius:0.75 yRadius:0.75] fill]; // 警告マークの縦棒を描きます。
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(14,3,1.5,1.5)] fill]; // 警告マークの点を描きます。
        } else if (running) { // 変換を実行している場合です。
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(13,3,3.5,3.5)] fill]; // 実行中を示す小さな丸を右下に描きます。
        } // 停止時は余計な状態マークを描きません。
        return YES; // 描画が完了したことを返します。
    }]; // テンプレート画像の作成を終了します。
    icon.template=YES; // macOSのダークモードやメニューバーの色に自動対応します。
    return icon; // 作成したA1156アイコンを返します。
} // メニューバーアイコンの生成を終了します。

@interface RemoteDiagram : NSView // A1156の実物に合わせたリモコン図を描くクラスです。
@property(nonatomic) NSInteger selectedRow; // 選択中のボタン番号です。
+ (NSRect)buttonRect:(NSInteger)row; // 各ボタンの図上の位置を返します。
@end // リモコン図クラスの宣言を終了します。

static NSColor *DiagramColor(CGFloat red, CGFloat green, CGFloat blue) { // アイコンと同じRGB値から表示色を作成します。
    return [NSColor colorWithSRGBRed:red/255.0 green:green/255.0 blue:blue/255.0 alpha:1]; // 色を不透明のsRGBとして返します。
} // 色の変換を終了します。

static void DiagramTriangle(NSPoint a, NSPoint b, NSPoint c) { // 再生・曲送りの三角形を描画します。
    NSBezierPath *triangle=[NSBezierPath bezierPath]; // 三角形の輪郭を作ります。
    [triangle moveToPoint:a]; // 最初の頂点を指定します。
    [triangle lineToPoint:b]; // 2番目の頂点を指定します。
    [triangle lineToPoint:c]; // 3番目の頂点を指定します。
    [triangle closePath]; // 三角形を閉じます。
    [triangle fill]; // 現在の塗り色で三角形を描きます。
} // 三角形の描画を終了します。

@implementation RemoteDiagram // アイコンと同じ外観のA1156だけを描画します。
+ (NSRect)buttonRect:(NSInteger)row { // 760×760の座標系に対応するクリック範囲を返します。
    switch (row) { // 各ボタンに重ならないクリック領域を割り当てます。
        case 0: return NSMakeRect(337,569,86,70); // 円形リング上部の音量＋です。
        case 1: return NSMakeRect(337,399,86,70); // 円形リング下部の音量－です。
        case 2: return NSMakeRect(267,479,64,80); // 左の前の曲です。
        case 3: return NSMakeRect(429,479,64,80); // 右の次の曲です。
        case 4: return NSMakeRect(331,469,98,100); // 中央の再生／停止です。
        default: return NSMakeRect(307,306,146,72); // 独立したMENUボタンです。
    } // 座標の選択を閉じます。
} // ボタン位置を返す処理を終了します。

- (void)drawRect:(NSRect)dirtyRect { // 背景やWキーを描かず、白いリモコンを中央に描画します。
    [super drawRect:dirtyRect]; // 通常のビュー描画を実行します。
    NSBezierPath *body=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(254,15,252,731) xRadius:42 yRadius:42]; // アプリアイコンと同じ縦長の白い本体です。
    [[NSColor whiteColor] setFill]; // 本体を白くします。
    [body fill]; // A1156の本体を描画します。
    [NSGraphicsContext saveGraphicsState]; // 送信窓を本体内に描くため描画状態を保存します。
    [body addClip]; // 本体の丸い輪郭より外に描画しないようにします。
    [DiagramColor(62,64,66) setFill]; // アプリアイコンと同じ濃いグレーです。
    NSRectFill(NSMakeRect(254,690,252,56)); // 本体上端の赤外線送信窓を描きます。
    [NSGraphicsContext restoreGraphicsState]; // リモコン本体のクリップを解除します。
    [DiagramColor(146,148,151) setStroke]; // アイコンと同じ本体の輪郭色です。
    body.lineWidth=5; // 本体の輪郭を指定します。
    [body stroke]; // 本体の枠を描きます。
    NSBezierPath *ring=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(272,411,216,216)]; // アイコンと同じ位置の円形リングです。
    [DiagramColor(229,229,230) setFill]; // 円形リングを薄いグレーにします。
    [ring fill]; // 立体効果のない操作リングを描きます。
    [DiagramColor(143,146,149) setStroke]; // 操作リングの輪郭色です。
    ring.lineWidth=4; // リングの線幅を指定します。
    [ring stroke]; // 操作リングの枠を描画します。
    NSBezierPath *center=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(329,468,102,102)]; // 中央の再生停止ボタンです。
    [[NSColor whiteColor] setFill]; // 中央ボタンを白くします。
    [center fill]; // 中央の丸を描画します。
    center.lineWidth=4; // 中央の線幅を指定します。
    [center stroke]; // 中央ボタンの枠を描画します。
    NSBezierPath *menu=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(311,316,138,56) xRadius:28 yRadius:28]; // 独立した楕円形のMENUボタンです。
    [menu fill]; // MENUボタンを白で描画します。
    [DiagramColor(146,148,151) setStroke]; // MENUボタンの輪郭をグレーにします。
    menu.lineWidth=4; // MENUボタンの枠の太さです。
    [menu stroke]; // MENUの輪郭を描画します。
    [DiagramColor(103,105,107) setFill]; // 各ボタンの記号をアイコンと同じグレーにします。
    NSRectFill(NSMakeRect(367,594.5,26,7)); // 音量＋の横線を描画します。
    NSRectFill(NSMakeRect(376.5,585,7,26)); // 音量＋の縦線を描画します。
    NSRectFill(NSMakeRect(367,436.5,26,7)); // 音量－の横線を描画します。
    DiagramTriangle(NSMakePoint(357,532),NSMakePoint(357,506),NSMakePoint(381,519)); // 再生マークを描画します。
    NSRectFill(NSMakeRect(387,506,7,26)); // 一時停止マークの左線を描画します。
    NSRectFill(NSMakeRect(399,506,7,26)); // 一時停止マークの右線を描画します。
    NSRectFill(NSMakeRect(288,508,4,22)); // 前の曲マークの縦線を描画します。
    DiagramTriangle(NSMakePoint(310,530),NSMakePoint(292,519),NSMakePoint(310,508)); // 前の曲の左三角を描画します。
    DiagramTriangle(NSMakePoint(328,530),NSMakePoint(310,519),NSMakePoint(328,508)); // 前の曲の右三角を描画します。
    DiagramTriangle(NSMakePoint(432,530),NSMakePoint(450,519),NSMakePoint(432,508)); // 次の曲の左三角を描画します。
    DiagramTriangle(NSMakePoint(450,530),NSMakePoint(468,519),NSMakePoint(450,508)); // 次の曲の右三角を描画します。
    NSRectFill(NSMakeRect(469,508,4,22)); // 次の曲マークの縦線を描画します。
    NSDictionary *attributes=@{NSFontAttributeName:[NSFont boldSystemFontOfSize:24],NSForegroundColorAttributeName:DiagramColor(103,105,107)}; // MENUの文字色とフォントです。
    NSSize menuTextSize=[@"MENU" sizeWithAttributes:attributes]; // MENU文字の実際の幅と高さを取得します。
    [@"MENU" drawAtPoint:NSMakePoint(380-menuTextSize.width/2,344-menuTextSize.height/2) withAttributes:attributes]; // MENUの中央に文字を描きます。
    if (self.selectedRow>=0 && self.selectedRow<ButtonCount) { // 有効なボタンを選択中の場合です。
        NSRect selected=[RemoteDiagram buttonRect:self.selectedRow]; // 選択したボタンの位置を取得します。
        NSBezierPath *highlight=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(selected,-2,-2) xRadius:15 yRadius:15]; // 選択範囲を囲む角丸枠です。
        [[NSColor colorWithSRGBRed:0.10 green:0.48 blue:0.96 alpha:0.13] setFill]; // 淡い青でクリック領域を強調します。
        [highlight fill]; // 選択部分だけに色を付けます。
        [[NSColor colorWithSRGBRed:0.15 green:0.47 blue:0.86 alpha:1] setStroke]; // 選択枠を青にします。
        highlight.lineWidth=5; // 縮小しても見える太さです。
        [highlight stroke]; // 選択枠を描画します。
    } // 選択表示を終了します。
} // リモコン図の描画を終了します。
@end // リモコン図クラスの実装を閉じます。

@interface Mapper : NSObject <NSApplicationDelegate, NSWindowDelegate> // アプリの処理をまとめます。
@property(nonatomic,strong) NSWindow *window; // 設定ウィンドウです。
@property(nonatomic,strong) NSTextField *status; // 接続状況を表示します。
@property(nonatomic,strong) NSTextField *permission; // 権限の状態を表示します。
@property(nonatomic,strong) NSTextView *logView; // IR入力の診断ログを表示します。
@property(nonatomic,strong) NSTextField *testField; // キーボード入力テスト欄です。
@property(nonatomic,strong) NSButton *startButton; // 開始・停止ボタンです。
@property(nonatomic,strong) NSButton *loginCheck; // ログイン時の自動起動チェックボックスです。
@property(nonatomic,strong) NSButton *autoCheck; // 起動時の自動変換チェックボックスです。
@property(nonatomic,strong) NSTextField *loginStatus; // ログイン起動の登録状態を表示します。
@property(nonatomic,strong) NSTimer *permissionTimer; // アクセシビリティ権限を定期確認します。
@property(nonatomic) BOOL pendingStart; // 権限が許可されるまで自動変換開始を待機します。
@property(nonatomic,strong) NSMutableArray<NSButton *> *keyButtons; // キー割り当てボタンです。
@property(nonatomic,strong) NSMutableArray<NSTextField *> *rowLabels; // 各ボタン名のラベルを保持します。
@property(nonatomic,strong) RemoteDiagram *remoteDiagram; // A1156の操作図を表示します。
@property(nonatomic,strong) NSTextField *diagramSelection; // 図で選択されたボタン名を表示します。
@property(nonatomic) NSInteger selectedRow; // 図で選択されたリモコンボタンです。
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *mappings; // キーコードと修飾キーの一覧です。
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSNumber *> *learned; // 学習されたHID信号です。
@property(nonatomic,strong) NSArray<NSString *> *names; // リモコンのボタン名です。
@property(nonatomic,strong) id keyboardMonitor; // キー登録用の監視オブジェクトです。
@property(nonatomic,strong) NSTimer *releaseTimer; // 短押しのキー解放を管理します。
@property(nonatomic,strong) NSTimer *safetyTimer; // 押しっぱなしの事故を防ぎます。
@property(nonatomic,strong) NSStatusItem *statusItem; // メニューバー項目です。
@property(nonatomic) IOHIDDeviceRef receiver; // 赤外線受信機です。
@property(nonatomic) IOHIDQueueRef queue; // HID信号のキューです。
@property(nonatomic) NSInteger recording; // 登録中のキーの行番号です。
@property(nonatomic) NSInteger learning; // 学習中のリモコンボタンの行番号です。
@property(nonatomic) NSInteger activeRow; // 現在押している行番号です。
@property(nonatomic) uint64_t activeUsage; // 現在のHID用途識別子です。
@property(nonatomic) CGKeyCode activeKey; // 現在押している仮想キーです。
@property(nonatomic) BOOL activeMedia; // 現在の出力がメディアキーかを示します。
@property(nonatomic,strong) NSTask *ejectTask; // 光学ディスク取り出しの実行中タスクです。
@property(nonatomic) NSTimeInterval lastEjectAt; // 連打による取り出しの重複を防ぐ時刻です。
@property(nonatomic) CGEventFlags activeFlags; // 現在の修飾キーです。
@property(nonatomic) NSTimeInterval pressedAt; // 現在のキーを押した時刻です。
@property(nonatomic) BOOL running; // 変換が動作中かどうかです。
@property(nonatomic) BOOL shared; // 共有モードで受信しているかです。
- (void)receiveValue:(IOHIDValueRef)value; // HID入力を処理します。
- (void)stop; // 変換を停止します。
- (void)releaseKey; // 生成したキーを解放します。
- (NSArray *)defaults; // 初期設定を取得します。
- (void)buildMenu; // メニューを構築します。
- (void)buildWindow; // ウィンドウを構築します。
- (void)captureKey:(NSEvent *)event; // キー登録を処理します。
- (void)updatePermission; // 権限状態を更新します。
- (void)updateStatus; // 変換状態を更新します。
- (void)start; // 変換を開始します。
- (void)postKey:(BOOL)down; // キーイベントを送ります。
- (BOOL)allStandard; // 全ボタンが標準動作か調べます。
- (NSDictionary *)standardMappingForRow:(NSInteger)row; // ボタンの標準設定を取得します。
- (NSInteger)mediaKeyForRow:(NSInteger)row page:(uint32_t)page usage:(uint32_t)usage; // 標準メディアキーを判定します。
- (void)refreshKeys; // 設定表示を更新します。
- (void)ejectDisc; // 光学ディスクを安全に取り出します。
- (void)log:(NSString *)message; // 診断ログを書き込みます。
- (void)checkPermission:(id)sender; // 権限を確認し、必要なら変換を開始します。
- (void)updateLogin; // ログイン起動の状態を更新します。
- (NSString *)displayMapping:(NSInteger)row; // 設定を現在の言語で表示します。
- (void)updateNames; // リモコンボタンの名前を現言語にします。
- (NSString *)agentPath; // 専用LaunchAgentのパスを取得します。
- (BOOL)isOwnAgent:(NSDictionary *)agent; // 他の起動項目を書き換えないために検証します。
- (void)selectRow:(NSInteger)row; // 選択したリモコンボタンをハイライトします。
- (void)buildRemoteDiagram:(NSView *)view; // リモコンの操作図を作成します。
- (void)record:(NSButton *)sender; // 選択されたボタンのキー登録を開始します。
@end // アプリクラスの宣言を閉じます。

static void QueueReady(void *context, IOReturn result, void *sender) { // HIDキューが入力を通知します。
    if (result != kIOReturnSuccess) return; // エラー通知は処理しません。
    Mapper *mapper = (__bridge Mapper *)context; // アプリのインスタンスを取得します。
    IOHIDQueueRef queue = (IOHIDQueueRef)sender; // 通知元のキューを取得します。
    IOHIDValueRef value = NULL; // 読み出す値を準備します。
    while ((value = IOHIDQueueCopyNextValueWithTimeout(queue, 0.0)) != NULL) { // 待たずにすべての入力を取得します。
        [mapper receiveValue:value]; // 取得した入力を処理します。
        CFRelease(value); // Core Foundationオブジェクトを解放します。
    } // 入力読み出しを終了します。
} // キュー通知関数を閉じます。

static NSTextField *Label(NSString *text, NSRect frame, CGFloat size) { // 共通のラベル生成関数です。
    NSTextField *label = [[NSTextField alloc] initWithFrame:frame]; // ラベルを作成します。
    label.stringValue = text; // 表示する文字列を設定します。
    label.editable = NO; // 編集できないようにします。
    label.selectable = NO; // 選択できないようにします。
    label.bezeled = NO; // 枠線を消します。
    label.drawsBackground = NO; // 背景を透明にします。
    label.font = [NSFont systemFontOfSize:size]; // フォントの大きさを設定します。
    return label; // ラベルを返します。
} // ラベル生成関数を閉じます。

@implementation Mapper // アプリの動作を実装します。
- (void)applicationDidFinishLaunching:(NSNotification *)note { // 起動時の初期化です。
    self.recording = -1; // キー登録はまだ行いません。
    self.learning = -1; // IR学習はまだ行いません。
    self.activeRow = -1; // 押し下げ中のキーはありません。
    self.selectedRow=4; // 初期表示では中央の再生／停止を選択します。
    NSUserDefaults *prefs=[NSUserDefaults standardUserDefaults]; // アプリの設定を取得します。
    [prefs registerDefaults:@{LanguageKey:@"ja",AutoStartKey:@YES}]; // 初期言語を日本語、自動変換をオンにします。
    EnglishUI=[[prefs stringForKey:LanguageKey] isEqualToString:@"en"]; // 前回選択した言語を読み込みます。
    [self updateNames]; // 現在の言語でリモコン名を作ります。
    self.keyButtons = [NSMutableArray array]; // UIボタンの配列を準備します。
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:MappingKey]; // 前回の割り当てを読みます。
    BOOL valid = saved.count == ButtonCount; // 保存件数を確認します。
    for (id row in saved) { // 各設定の構造を検証します。
        if (![row isKindOfClass:[NSDictionary class]] || ![row[@"code"] isKindOfClass:[NSNumber class]] || ![row[@"flags"] isKindOfClass:[NSNumber class]] || ![row[@"name"] isKindOfClass:[NSString class]]) valid = NO; // 不正なデータを除外します。
    } // 設定の検証を終了します。
    self.mappings = valid ? [saved mutableCopy] : [[self defaults] mutableCopy]; // 保存設定か初期設定を使います。
    self.learned = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:LearningKey] mutableCopy] ?: [NSMutableDictionary dictionary]; // 学習済みの信号を読みます。
    [self buildMenu]; // アプリメニューを用意します。
    NSImage *appIcon=[NSImage imageNamed:@"AppIcon"]; // バンドルのアプリアイコンを読み込みます。
    if (appIcon) NSApp.applicationIconImage=appIcon; // アプリのアイコンを設定します。
    [self buildWindow]; // 設定画面を用意します。
    __weak Mapper *weakSelf = self; // 循環参照を避けます。
    self.keyboardMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) { // アプリ内でのみキー登録を受け付けます。
        Mapper *strongSelf = weakSelf; // アプリが生きているか確認します。
        if (!strongSelf || strongSelf.recording < 0) return event; // 登録中以外は普通のキーボード操作です。
        [strongSelf captureKey:event]; // 押されたキーを割り当てます。
        return nil; // 登録用のキーを他のUIに伝播させません。
    }]; // キー監視を開始します。
    [self updatePermission]; // 入力権限を表示します。
    [self updateStatus]; // 保存済みの標準設定も起動直後に反映します。
    [self updateLogin]; // ログイン起動の登録状態を表示します。
    self.permissionTimer=[NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(checkPermission:) userInfo:nil repeats:YES]; // 2秒ごとに権限を確認します。
    BOOL loginLaunch=[[NSProcessInfo processInfo].arguments containsObject:@"--login-start"]; // ログイン経由の起動か判定します。
    if ([prefs boolForKey:AutoStartKey]) [self start]; // 自動変換が有効なら起動時に開始します。
    if (!loginLaunch) { // 手動起動時だけ設定を表示しログイン時はメニューバーのみで待機します。
        [self.window makeKeyAndOrderFront:nil]; // 設定ウィンドウを表示します。
        [NSApp activateIgnoringOtherApps:YES]; // アプリを前面に表示します。
    } // ログイン時は権限の状態に関わらずメニューバーだけに常駐します。
} // 起動時処理を閉じます。

- (NSArray *)defaults { // 初期キー割り当てを作ります。
    return @[@{@"code":@(kVK_Space),@"flags":@0,@"name":@"Space"}, @{@"code":@(kVK_ANSI_S),@"flags":@0,@"name":@"S"}, @{@"code":@(kVK_ANSI_A),@"flags":@0,@"name":@"A"}, @{@"code":@(kVK_ANSI_D),@"flags":@0,@"name":@"D"}, @{@"code":@(kVK_ANSI_W),@"flags":@0,@"name":@"W"}, @{@"code":@(kVK_Escape),@"flags":@0,@"name":@"Esc"}]; // 再生ボタンをWに設定します。
} // 初期設定関数を閉じます。

- (void)buildMenu { // アプリとメニューバーのメニューを構築します。
    NSMenu *main = [[NSMenu alloc] initWithTitle:@""]; // メインメニューを作ります。
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"Apple Remote Mapper" action:nil keyEquivalent:@""]; // アプリメニュー項目です。
    [main addItem:root]; // メインメニューに追加します。
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"Apple Remote Mapper"]; // アプリのサブメニューです。
    [app addItemWithTitle:T(@"Apple Remote Mapperを終了",@"Quit Apple Remote Mapper") action:@selector(terminate:) keyEquivalent:@"q"]; // 終了操作を用意します。
    root.submenu = app; // サブメニューを接続します。
    NSApp.mainMenu = main; // システムメニューを設定します。
    if (!self.statusItem) self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength]; // 言語変更時も既存の常駐メニューを再利用します。
    self.statusItem.button.title = @""; // IRという文字を表示しません。
    self.statusItem.button.image=A1156StatusIcon(self.running,self.pendingStart); // A1156専用の小さなアイコンを表示します。
    self.statusItem.button.imagePosition=NSImageOnly; // アイコンだけをメニューバーに表示します。
    self.statusItem.button.toolTip=@"Apple Remote Mapper"; // カーソルを合わせた場合にアプリ名を表示します。
    [self.statusItem.button setAccessibilityLabel:@"Apple Remote Mapper"]; // VoiceOverでアプリを識別できるようにします。
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Apple Remote Mapper"]; // 常駐メニューを作ります。
    [menu addItemWithTitle:T(@"停止中",@"Stopped") action:nil keyEquivalent:@""]; // メニューの先頭に現在の変換状態を表示します。
    [menu addItem:[NSMenuItem separatorItem]]; // 状態表示と操作項目を区切ります。
    NSMenuItem *show = [menu addItemWithTitle:T(@"設定を表示",@"Show Settings") action:@selector(showWindow:) keyEquivalent:@""]; // 設定画面を開く項目です。
    show.target = self; // 対象を自分に設定します。
    NSMenuItem *toggle = [menu addItemWithTitle:T(@"変換を開始／停止",@"Start / Stop Mapping") action:@selector(toggle:) keyEquivalent:@""]; // 変換を切り替えます。
    toggle.target = self; // 対象を自分に設定します。
    [menu addItem:[NSMenuItem separatorItem]]; // 区切り線を追加します。
    NSMenuItem *quit=[menu addItemWithTitle:T(@"終了",@"Quit") action:@selector(terminate:) keyEquivalent:@""]; // 終了項目を作ります。
    quit.target=NSApp; // Dockがなくても終了操作が確実に機能するようにします。
    self.statusItem.menu = menu; // 常駐メニューを設定します。
} // メニュー作成を終了します。

- (NSButton *)button:(NSString *)title frame:(NSRect)frame action:(SEL)action { // 共通ボタンを作ります。
    NSButton *button = [[NSButton alloc] initWithFrame:frame]; // ボタンを生成します。
    button.title = title; // ボタンに名前を付けます。
    button.bezelStyle = NSBezelStyleRounded; // Catalina標準の見た目にします。
    button.target = self; // ターゲットを自分にします。
    button.action = action; // 押されたときの処理を登録します。
    [self.window.contentView addSubview:button]; // ウィンドウに追加します。
    return button; // 作成したボタンを返します。
} // ボタン生成を閉じます。

- (void)buildWindow { // 設定画面を作ります。
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,880,692) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO]; // 固定サイズの設定画面です。
    self.window.title = @"Apple Remote Mapper v2.0"; // タイトルを設定します。
    self.window.delegate = self; // 閉じる操作を受け取ります。
    self.window.releasedWhenClosed = NO; // ウィンドウを再表示できるようにします。
    [self.window center]; // 画面中央に配置します。
    NSView *view = self.window.contentView; // コンテンツ領域を取得します。
    NSTextField *title = Label(@"Apple Remote Mapper", NSMakeRect(24,638,610,34), 25); // アプリ名を表示します。
    title.font = [NSFont boldSystemFontOfSize:25]; // 見出しを太字にします。
    [view addSubview:title]; // 見出しを追加します。
    [view addSubview:Label(T(@"言語",@"Language"),NSMakeRect(638,645,80,21),12)]; // 言語選択のラベルです。
    NSPopUpButton *language=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(716,636,140,32) pullsDown:NO]; // 日本語と英語を切り替えるメニューです。
    [language addItemsWithTitles:@[@"日本語",@"English"]]; // どちらの言語からも選びやすくします。
    [language selectItemAtIndex:EnglishUI ? 1 : 0]; // 現在の言語を選択します。
    language.target=self; // 言語変更をこのアプリが処理します。
    language.action=@selector(changeLanguage:); // 言語変更の処理を登録します。
    [view addSubview:language]; // 言語メニューを追加します。
    [view addSubview:Label(T(@"A1156  •  内蔵IR受信機  •  macOS Catalina",@"A1156  •  Built-in IR receiver  •  macOS Catalina"), NSMakeRect(24,612,830,22), 13)]; // 対応情報を表示します。
    self.status = Label(T(@"停止中 — 開始を押してください",@"Stopped — press Start"), NSMakeRect(24,585,832,22), 13); // 動作状況を表示します。
    [view addSubview:self.status]; // ステータスを画面に追加します。
    self.permission = Label(@"", NSMakeRect(24,554,475,23), 12); // アクセシビリティ状態を表示します。
    [view addSubview:self.permission]; // 権限のラベルを追加します。
    [self button:T(@"入力権限を設定",@"Open Permissions") frame:NSMakeRect(668,549,188,32) action:@selector(requestPermission:)]; // 権限設定ボタンです。
    [self button:T(@"権限を再確認",@"Recheck") frame:NSMakeRect(508,549,152,32) action:@selector(checkPermission:)]; // いつでも権限を再確認できます。
    self.loginCheck=[NSButton checkboxWithTitle:T(@"ログイン時に起動",@"Launch at login") target:self action:@selector(toggleLogin:)]; // ログイン起動のオン・オフです。
    self.loginCheck.frame=NSMakeRect(24,515,255,28); // ログイン起動のチェックボックスを配置します。
    [view addSubview:self.loginCheck]; // チェックボックスを追加します。
    self.autoCheck=[NSButton checkboxWithTitle:T(@"起動時に変換を開始",@"Start mapping on launch") target:self action:@selector(toggleAuto:)]; // 自動変換のオン・オフです。
    self.autoCheck.frame=NSMakeRect(294,515,350,28); // 自動変換のチェックボックスを配置します。
    [view addSubview:self.autoCheck]; // チェックボックスを追加します。
    self.autoCheck.state=[[NSUserDefaults standardUserDefaults] boolForKey:AutoStartKey] ? NSControlStateValueOn : NSControlStateValueOff; // 保存された自動変換設定を反映します。
    self.loginStatus=Label(@"",NSMakeRect(24,485,832,23),12); // ログイン自動起動の説明欄です。
    [view addSubview:self.loginStatus]; // 説明欄を追加します。
    [view addSubview:Label(T(@"図のボタンでキー登録",@"Click remote to assign"), NSMakeRect(28,447,208,20), 12)]; // 実物と同じ配置の図を案内します。
    [view addSubview:Label(T(@"ボタン / 現在の割り当て",@"Button / Current action"), NSMakeRect(248,447,360,20), 12)]; // 右側の割り当て一覧を案内します。
    [self buildRemoteDiagram:view]; // A1156のクリック可能な図を構築します。
    self.rowLabels=[NSMutableArray array]; // ボタン名ラベルを保存する配列です。
    for (NSInteger i=0; i<ButtonCount; i++) { // 6個の割り当て行を作ります。
        CGFloat y = 410 - i*39; // 行ごとの位置を指定します。
        NSTextField *rowLabel=Label(self.names[i],NSMakeRect(248,y+5,104,24),13); // リモコンボタン名を表示します。
        [view addSubview:rowLabel]; // 右側のボタン名を追加します。
        [self.rowLabels addObject:rowLabel]; // 選択時に色を更新できるようにします。
        NSButton *key = [self button:[self displayMapping:i] frame:NSMakeRect(352,y,164,34) action:@selector(record:)]; // キー登録ボタンです。
        key.tag = i; // 行番号を設定します。
        key.toolTip=[self displayMapping:i]; // 長い割り当て名はツールチップでも確認できます。
        [self.keyButtons addObject:key]; // 登録ボタンを覚えておきます。
        NSButton *standard = [self button:T(@"標準動作",@"Standard") frame:NSMakeRect(520,y,92,34) action:@selector(useStandard:)]; // このボタン本来の操作を選択します。
        standard.tag = i; // 標準動作を設定する行番号です。
        NSButton *eject = [self button:T(@"⏏ 取り出し",@"⏏ Eject") frame:NSMakeRect(616,y,104,34) action:@selector(useEject:)]; // CDやDVDの取り出しを割り当てます。
        eject.tag = i; // 取り出しを設定する行番号です。
        NSButton *learn = [self button:T(@"IR学習",@"Learn IR") frame:NSMakeRect(724,y,76,34) action:@selector(learn:)]; // 受信信号学習ボタンです。
        learn.tag = i; // 学習対象の行番号です。
        NSButton *off = [self button:T(@"無効",@"Off") frame:NSMakeRect(804,y,52,34) action:@selector(disable:)]; // キー割り当てを無効化するボタンです。
        off.tag = i; // 無効化対象の行番号です。
    } // 割り当て行の構築を終了します。
    [self selectRow:self.selectedRow]; // リモコン図と右側一覧の選択を同期します。
    self.startButton = [self button:T(@"変換を開始",@"Start Mapping") frame:NSMakeRect(24,157,202,36) action:@selector(toggle:)]; // 開始・停止ボタンです。
    [self button:T(@"すべて標準",@"All Standard") frame:NSMakeRect(234,157,202,36) action:@selector(allNative:)]; // 全ボタンをmacOS本来の操作へ戻します。
    [self button:T(@"初期キー設定",@"Reset Keys") frame:NSMakeRect(444,157,202,36) action:@selector(reset:)]; // v1.0の初期キー設定に戻します。
    [self button:T(@"IR学習を消去",@"Clear IR Learning") frame:NSMakeRect(654,157,202,36) action:@selector(clearLearning:)]; // IR学習のリセットです。
    self.testField = [[NSTextField alloc] initWithFrame:NSMakeRect(24,120,832,29)]; // テスト入力欄を追加します。
    self.testField.placeholderString = T(@"テスト：ここをクリックしてリモコンを押す",@"Test: click here and press a remote button"); // テスト方法を表示します。
    [view addSubview:self.testField]; // テスト欄を追加します。
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(24,23,832,88)]; // 診断ログの枠を作ります。
    scroll.hasVerticalScroller = YES; // スクロールを可能にします。
    scroll.borderType = NSBezelBorder; // ログ枠を付けます。
    self.logView = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds]; // ログ本文を作ります。
    self.logView.editable = NO; // ログを書き換えられないようにします。
    self.logView.font = [NSFont userFixedPitchFontOfSize:11]; // ログを等幅表示します。
    self.logView.autoresizingMask = NSViewWidthSizable; // 横幅を追従させます。
    scroll.documentView = self.logView; // ログをスクロール枠に接続します。
    [view addSubview:scroll]; // ログ枠を追加します。
    [self log:T(@"準備完了。変換を開始してください。",@"Ready. Start mapping to use the remote.")]; // 最初のログを書き込みます。
} // 画面構築を終了します。

- (void)buildRemoteDiagram:(NSView *)view { // リモコンの画像と押せるボタンを作ります。
    self.remoteDiagram=[[RemoteDiagram alloc] initWithFrame:NSMakeRect(16,220,224,224)]; // 設定画面の左側中央にリモコンを大きく配置します。
    self.remoteDiagram.bounds=NSMakeRect(0,0,760,760); // 縦横比を変えずに中央のリモコンを表示します。
    self.remoteDiagram.selectedRow=self.selectedRow; // 現在選択しているボタンを表示します。
    [view addSubview:self.remoteDiagram]; // 図をウィンドウに追加します。
    for (NSInteger i=0;i<ButtonCount;i++) { // 図の6ボタンを作ります。
        NSButton *button=[[NSButton alloc] initWithFrame:[RemoteDiagram buttonRect:i]]; // 実物と同じ位置に操作ボタンを置きます。
        button.bordered=NO; // 図に重ねるため標準のボタン枠を消します。
        button.title=@""; // 記号はビュー側で描画しているため重ねません。
        button.transparent=YES; // 原画の上に透明なクリック領域を作ります。
        button.tag=i; // IRと同じボタン番号を付けます。
        button.target=self; // 図の選択操作をアプリに送ります。
        button.action=@selector(selectRemote:); // 図をクリックしたときに対応するボタンを選びます。
        button.toolTip=[NSString stringWithFormat:T(@"%@ のキーを変更",@"Assign key for %@"),self.names[i]]; // ボタンの操作をツールチップに表示します。
        [button setAccessibilityLabel:self.names[i]]; // VoiceOverでもボタンの位置を理解できます。
        [self.remoteDiagram addSubview:button]; // 図の上に押せるボタンを追加します。
    } // 図の操作ボタン作成を終了します。
    self.diagramSelection=Label(@"",NSMakeRect(24,201,208,21),12); // 現在選択したボタンの表示です。
    self.diagramSelection.textColor=NSColor.secondaryLabelColor; // ダークモードにも対応した選択名の文字色です。
    self.diagramSelection.alignment=NSTextAlignmentCenter; // 図の中央に合わせます。
    [view addSubview:self.diagramSelection]; // 選択名を画面に追加します。
} // リモコン図の構築を閉じます。

- (void)selectRow:(NSInteger)row { // 選択したボタンを図と一覧で強調します。
    if (row<0 || row>=ButtonCount) return; // 存在しないボタン番号を無視します。
    self.selectedRow=row; // 選択した位置を記憶します。
    self.remoteDiagram.selectedRow=row; // リモコン図に選択を反映します。
    [self.remoteDiagram setNeedsDisplay:YES]; // 選択の枠を描き直します。
    for (NSInteger i=0;i<(NSInteger)self.rowLabels.count;i++) { // 全ボタン名の見た目を更新します。
        NSTextField *label=self.rowLabels[i]; // 各ボタンの名前ラベルを取得します。
        label.textColor=i==row ? NSColor.controlAccentColor : NSColor.labelColor; // 選んだボタン名をアクセント色にします。
        label.font=i==row ? [NSFont boldSystemFontOfSize:13] : [NSFont systemFontOfSize:13]; // 選択された名前を太くします。
    } // 一覧の更新を閉じます。
    self.diagramSelection.stringValue=[NSString stringWithFormat:T(@"選択：%@",@"Selected: %@"),self.names[row]]; // 現在選んだボタンを文字でも示します。
} // リモコン選択処理を終了します。

- (void)selectRemote:(NSButton *)sender { // リモコン図のボタンがクリックされた場合です。
    NSInteger row=sender.tag; // 画像上で押したボタン番号を取得します。
    if (row<0 || row>=(NSInteger)self.keyButtons.count) return; // 不正な番号を無視します。
    [self record:self.keyButtons[row]]; // クリックした位置のキー登録をそのまま開始します。
    [self updateStatus]; // 接続状態を再表示します。
} // リモコン図のクリック処理を閉じます。

- (void)log:(NSString *)message { // 診断ログを更新します。
    NSString *line = [NSString stringWithFormat:@"%@\n", message]; // 改行付きの文字列にします。
    [self.logView.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:line attributes:@{NSFontAttributeName:[NSFont userFixedPitchFontOfSize:11]}]]; // ログ末尾に追加します。
    if (self.logView.string.length > 16000) [self.logView.textStorage deleteCharactersInRange:NSMakeRange(0,8000)]; // メモリ使用量を制限します。
    [self.logView scrollRangeToVisible:NSMakeRange(self.logView.string.length,0)]; // 最新のログを表示します。
} // ログ処理を閉じます。

- (void)save { // 設定を保存します。
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults]; // アプリ専用設定を取得します。
    [defaults setObject:self.mappings forKey:MappingKey]; // キー設定を保存します。
    [defaults setObject:self.learned forKey:LearningKey]; // IR設定を保存します。
} // 保存処理を閉じます。

- (void)refreshKeys { // キー割り当ての表示を更新します。
    for (NSInteger i=0;i<ButtonCount;i++) { self.keyButtons[i].title=[self displayMapping:i]; self.keyButtons[i].toolTip=[self displayMapping:i]; } // 全行の表示を更新します。
} // 表示更新を閉じます。

- (void)updateNames { // 現在の言語でリモコンボタン名を用意します。
    self.names=@[@"＋",@"－",T(@"◀ 左",@"◀ Left"),T(@"右 ▶",@"Right ▶"),T(@"再生／停止",@"Play / Pause"),@"MENU"]; // 6ボタンの名前です。
} // ボタン名更新を終了します。

- (NSString *)displayMapping:(NSInteger)row { // 保存済み設定を選択言語で表示します。
    NSDictionary *mapping=self.mappings[row]; // 対象行の設定です。
    NSInteger code=[mapping[@"code"] integerValue]; // 設定の種類を判別します。
    if (code==StandardCode) return [self standardMappingForRow:row][@"name"]; // 標準動作を現在の言語に翻訳します。
    if (code==DisabledCode) return T(@"無効",@"Disabled"); // 無効を翻訳します。
    if (code==EjectCode) return T(@"⏏ CD/DVD取り出し",@"⏏ Eject CD/DVD"); // 取り出しを翻訳します。
    return mapping[@"name"]; // キーボードのキー名はそのまま使います。
} // 表示変換を終了します。

- (void)changeLanguage:(NSPopUpButton *)sender { // 画面の言語を切り替えます。
    BOOL english=sender.indexOfSelectedItem==1; // 英語が選択されたか確認します。
    if (english==EnglishUI) return; // 同じ言語なら変更しません。
    [self releaseKey]; // キーを押したまま設定を変えないようにします。
    self.recording=-1; // キー登録を終了します。
    self.learning=-1; // IR学習を終了します。
    NSString *oldLog=[self.logView.string copy]; // 既存ログを保存します。
    NSString *oldTest=[self.testField.stringValue copy]; // テスト入力を保存します。
    NSWindow *old=self.window; // 古い設定ウィンドウを保持します。
    NSPoint origin=old.frame.origin; // ウィンドウ位置を覚えます。
    EnglishUI=english; // 選択された言語に変更します。
    [[NSUserDefaults standardUserDefaults] setObject:english ? @"en" : @"ja" forKey:LanguageKey]; // 次回も同じ言語で起動します。
    [self updateNames]; // リモコン名を翻訳します。
    self.keyButtons=[NSMutableArray array]; // 設定行の参照を作り直します。
    [self buildMenu]; // メニューを新しい言語にします。
    [self buildWindow]; // 新しい言語で画面を作り直します。
    self.logView.string=oldLog ?: @""; // 過去のログは元の言語のまま残します。
    self.testField.stringValue=oldTest ?: @""; // テスト入力を復元します。
    old.delegate=nil; // 古い画面の閉じる処理を無効化します。
    [old close]; // 古い画面を破棄します。
    [self.window setFrameOrigin:origin]; // 画面を以前の位置へ戻します。
    [self updatePermission]; // 権限表示を更新します。
    [self updateStatus]; // 変換状態を更新します。
    [self updateLogin]; // ログイン起動の状態を更新します。
    [self.window makeKeyAndOrderFront:nil]; // 新しい設定画面を表示します。
} // 言語切り替え処理を終了します。

- (NSString *)agentPath { // ユーザー単位のログイン起動ファイルを指定します。
    return [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"Library/LaunchAgents/%@.plist",AgentLabel]]; // 管理者権限が不要な専用パスです。
} // 起動設定パスを返します。

- (BOOL)isOwnAgent:(NSDictionary *)agent { // 専用ファイルの所有形式を確認します。
    if (![agent[@"Label"] isEqual:AgentLabel]) return NO; // 自分の識別子でなければ操作しません。
    NSArray *args=agent[@"ProgramArguments"]; // 起動引数を取得します。
    return [args isKindOfClass:[NSArray class]] && args.count==6 && [args[0] isEqual:@"/usr/bin/open"] && [args[1] isEqual:@"-g"] && [args[2] isEqual:@"-a"] && [args[3] isKindOfClass:[NSString class]] && [args[4] isEqual:@"--args"] && [args[5] isEqual:@"--login-start"]; // このアプリ形式のLaunchAgentか判定します。
} // 専用ファイル確認を終了します。

- (void)updateLogin { // 実際に登録された自動起動情報を表示します。
    NSDictionary *agent=[NSDictionary dictionaryWithContentsOfFile:[self agentPath]]; // ログイン起動ファイルを読みます。
    BOOL own=[self isOwnAgent:agent]; // このアプリ専用の登録か確認します。
    self.loginCheck.state=own ? NSControlStateValueOn : NSControlStateValueOff; // 実際の登録状態を表示します。
    if (own) { // 登録されている場合です。
        NSString *registered=agent[@"ProgramArguments"][3]; // 登録済みアプリの場所を取得します。
        BOOL same=[registered isEqualToString:[NSBundle mainBundle].bundlePath]; // 現在のアプリの場所と照合します。
        self.loginStatus.stringValue=same ? T(@"ログイン起動：登録済み（次回ログインから有効）",@"Login launch: registered (effective next login)") : T(@"登録先が異なります。チェックを外して再登録してください。",@"Registered path differs. Uncheck and register again."); // ファイル移動の注意を表示します。
    } else { // 未登録の場合です。
        self.loginStatus.stringValue=T(@"ログイン起動：未登録。先にアプリをApplicationsへコピーしてください。",@"Login launch: not registered. Install the app in Applications first."); // 安定した場所へのインストールを促します。
    } // 登録状態の確認を終えます。
} // ログイン状態の更新を終了します。

- (void)toggleLogin:(NSButton *)sender { // ユーザーの操作でログイン起動を登録・解除します。
    NSString *path=[self agentPath]; // 専用の起動設定パスです。
    NSFileManager *fm=[NSFileManager defaultManager]; // ファイル管理を準備します。
    BOOL exists=[fm fileExistsAtPath:path]; // 既存の設定があるか確認します。
    NSDictionary *old=exists ? [NSDictionary dictionaryWithContentsOfFile:path] : nil; // 既存設定を読みます。
    if (exists && ![self isOwnAgent:old]) { // 他のファイルは変更しません。
        [self log:T(@"既存のログイン設定が不明なため変更しません。",@"Unknown existing login item; no changes made.")]; // 上書きを避けたことを知らせます。
        [self updateLogin]; // 本来の登録状態へ表示を戻します。
        return; // 処理を中断します。
    } // 既存設定の保護を終了します。
    NSError *error=nil; // ファイル操作のエラーを保持します。
    if (sender.state==NSControlStateValueOn) { // 自動起動を有効にする場合です。
        NSString *app=[NSBundle mainBundle].bundlePath; // 現在起動しているアプリの実パスを取得します。
        NSString *parent=[app stringByDeletingLastPathComponent]; // アプリのインストール先を取得します。
        NSString *userApps=[NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]; // ユーザー専用Applicationsを指定します。
        if (![app.pathExtension.lowercaseString isEqualToString:@"app"] || !([parent isEqualToString:@"/Applications"] || [parent isEqualToString:userApps])) { // 一時的なビルド先やDMGからの登録を防ぎます。
            [self log:T(@"Applicationsにアプリをコピーし、そのアプリを開いてから登録してください。",@"Copy the app to Applications, launch that copy, then register.")]; // インストール方法を案内します。
            [self updateLogin]; // チェックを元に戻します。
            return; // 一時パスの登録はしません。
        } // インストール先確認を終了します。
        BOOL made=[fm createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:&error]; // 必要ならユーザーのLaunchAgentsフォルダを作ります。
        NSDictionary *agent=@{@"Label":AgentLabel,@"ProgramArguments":@[@"/usr/bin/open",@"-g",@"-a",app,@"--args",@"--login-start"],@"RunAtLoad":@YES,@"LimitLoadToSessionType":@"Aqua"}; // 次回のGUIログインでアプリを一度起動する設定です。
        if (!made || ![agent writeToFile:path atomically:YES]) { // 登録を書き込めなかった場合です。
            [self log:[NSString stringWithFormat:T(@"登録失敗：%@",@"Registration failed: %@"),error.localizedDescription ?: @"LaunchAgent write failed"]]; // エラーを通知します。
        } else { // 登録成功時です。
            [self log:T(@"自動起動を登録しました。次回のログインから有効になります。",@"Login launch registered. Effective next login.")]; // 次回のログインで有効になることを知らせます。
        } // 自動起動の登録を終了します。
    } else if (exists) { // 自動起動を解除する場合です。
        if (![fm removeItemAtPath:path error:&error]) [self log:[NSString stringWithFormat:T(@"解除失敗：%@",@"Removal failed: %@"),error.localizedDescription]]; // 自分の設定ファイルだけを削除します。
        else [self log:T(@"自動起動の登録を解除しました。",@"Login launch removed.")]; // 次回ログインからの登録解除を伝えます。
    } // 登録・解除の分岐を終了します。
    [self updateLogin]; // 実際の登録状態を再表示します。
} // ログイン起動設定を終了します。

- (void)toggleAuto:(NSButton *)sender { // 起動時の自動変換設定を変更します。
    BOOL enabled=sender.state==NSControlStateValueOn; // チェック状態を取得します。
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:AutoStartKey]; // 次回起動用の設定として保存します。
    if (!enabled && self.pendingStart) { self.pendingStart=NO; [self updateStatus]; } // 自動変換をオフにした場合は待機を解除します。
    [self log:enabled ? T(@"起動時の自動変換：オン",@"Auto-start mapping: On") : T(@"起動時の自動変換：オフ",@"Auto-start mapping: Off")]; // 設定結果を表示します。
} // 自動変換設定を終了します。

- (void)showWindow:(id)sender { // 設定画面を再表示します。
    [self.window makeKeyAndOrderFront:nil]; // ウィンドウを前面へ出します。
    [NSApp activateIgnoringOtherApps:YES]; // アプリをアクティブにします。
    [self updatePermission]; // システム権限を確認します。
} // 再表示処理を閉じます。

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible { // Dockからの再表示です。
    [self showWindow:nil]; // 設定画面を開きます。
    return YES; // 再表示を許可します。
} // Dock処理を閉じます。

- (BOOL)windowShouldClose:(NSWindow *)sender { // 閉じるボタンを処理します。
    self.recording = -1; // キー登録は中止します。
    self.learning = -1; // IR学習は中止します。
    [self refreshKeys]; // 表示を戻します。
    [sender orderOut:nil]; // アプリは停止せず画面だけ隠します。
    return NO; // ウィンドウの破棄を防ぎます。
} // 閉じる操作を閉じます。

- (void)updatePermission { // アクセシビリティ権限を表示します。
    BOOL granted=AXIsProcessTrusted(); // macOSから現在の権限状態を直接取得します。
    self.permission.stringValue=granted ? T(@"アクセシビリティ：許可済み",@"Accessibility: Granted") : T(@"アクセシビリティ：未許可（キー送信には必要）",@"Accessibility: Not Granted (required for key output)"); // 現在の状態を表示します。
    self.permission.textColor=granted ? [NSColor systemGreenColor] : [NSColor systemRedColor]; // 許可済みと未許可を色でも区別します。
} // 権限確認を終了します。

- (void)checkPermission:(id)sender { // 権限を定期的、または手動で再確認します。
    [self updatePermission]; // 表示を最新状態にします。
    BOOL granted=AXIsProcessTrusted(); // 現在の権限を取得します。
    if (self.pendingStart && granted) { // 権限待ちから許可済みになった場合です。
        self.pendingStart=NO; // 待機状態を解除します。
        [self start]; // 変換を自動開始します。
    } else if (self.running && !granted) { // 動作中に権限が失われた場合です。
        [self stop]; // 受信機を解放して標準操作へ戻します。
        self.pendingStart=YES; // 再許可まで待機します。
        [self updateStatus]; // 待機状態を表示します。
    } // 自動開始と権限喪失への対応を終えます。
} // 権限確認を終了します。

- (void)applicationDidBecomeActive:(NSNotification *)notification { // アプリに戻ったときの処理です。
    [self checkPermission:nil]; // 権限設定の変更を反映し必要なら変換を開始します。
} // 権限更新を終了します。

- (void)requestPermission:(id)sender { // 権限の設定を案内します。
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES}; // macOSの権限案内を有効にします。
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options); // アクセシビリティの許可を要求します。
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]]; // 設定画面を開きます。
    [self updatePermission]; // 表示を更新します。
} // 権限案内を閉じます。

- (void)record:(NSButton *)sender { // キー登録を開始します。
    [self selectRow:sender.tag]; // 図と一覧でこのボタンを強調します。
    [self releaseKey]; // 押し下げ中のキーを解放します。
    self.learning = -1; // IR学習は中止します。
    [self refreshKeys]; // 以前の登録表示を戻します。
    self.recording = sender.tag; // 対象の行を覚えます。
    sender.title = T(@"割り当てたいキーを押す",@"Press a key to assign"); // 操作を案内します。
    [self.window makeFirstResponder:nil]; // テスト欄の文字入力を解除します。
} // キー登録開始を閉じます。

- (void)captureKey:(NSEvent *)event { // キーボードで押したキーを登録します。
    NSInteger row = self.recording; // 登録対象を取得します。
    self.recording = -1; // 登録を終了します。
    NSEventModifierFlags modifiers = event.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagOption|NSEventModifierFlagControl); // 必要な修飾キーだけ取り出します。
    NSMutableString *label = [NSMutableString string]; // 表示名を組み立てます。
    if (modifiers & NSEventModifierFlagControl) [label appendString:@"⌃"]; // Controlを表示します。
    if (modifiers & NSEventModifierFlagOption) [label appendString:@"⌥"]; // Optionを表示します。
    if (modifiers & NSEventModifierFlagShift) [label appendString:@"⇧"]; // Shiftを表示します。
    if (modifiers & NSEventModifierFlagCommand) [label appendString:@"⌘"]; // Commandを表示します。
    NSDictionary *special = @{@(kVK_Space):@"Space",@(kVK_Escape):@"Esc",@(kVK_Return):@"Return",@(kVK_Tab):@"Tab",@(kVK_Delete):@"Delete",@(kVK_ForwardDelete):@"Forward Delete",@(kVK_UpArrow):@"↑",@(kVK_DownArrow):@"↓",@(kVK_LeftArrow):@"←",@(kVK_RightArrow):@"→",@(kVK_F1):@"F1",@(kVK_F2):@"F2",@(kVK_F3):@"F3",@(kVK_F4):@"F4",@(kVK_F5):@"F5",@(kVK_F6):@"F6",@(kVK_F7):@"F7",@(kVK_F8):@"F8",@(kVK_F9):@"F9",@(kVK_F10):@"F10",@(kVK_F11):@"F11",@(kVK_F12):@"F12"}; // 特殊キーの名前表です。
    NSString *name = special[@(event.keyCode)] ?: event.charactersIgnoringModifiers.uppercaseString; // キー名を取得します。
    if (name.length == 0 || [name characterAtIndex:0] < 32 || [name characterAtIndex:0] >= 0xF700) name = [NSString stringWithFormat:@"Key %u",(unsigned)event.keyCode]; // 表示不能な名前はコードで表示します。
    [label appendString:name]; // キー名称を追加します。
    self.mappings[row] = @{@"code":@(event.keyCode),@"flags":@((uint64_t)modifiers),@"name":label}; // 仮想キーコードと組み合わせを保存します。
    [self save]; // 永続保存します。
    [self refreshKeys]; // 画面に反映します。
    [self updateStatus]; // 標準のみの状態から変更されたことを反映します。
} // キー登録を終了します。

- (void)disable:(NSButton *)sender { // 指定ボタンの変換を無効化します。
    [self selectRow:sender.tag]; // 図と一覧でこのボタンを強調します。
    [self releaseKey]; // 押しているキーを解放します。
    self.recording = -1; // キー登録を中止します。
    self.learning = -1; // IR学習も中止します。
    self.mappings[sender.tag] = @{@"code":@(DisabledCode),@"flags":@0,@"name":T(@"無効",@"Disabled")}; // 無効化を保存します。
    [self save]; // 設定を保存します。
    [self refreshKeys]; // 表示を更新します。
    [self updateStatus]; // 現在の動作状態を反映します。
} // 無効化処理を閉じます。

- (NSDictionary *)standardMappingForRow:(NSInteger)row { // 本来の操作の設定を生成します。
    NSArray *names = @[T(@"標準：音量アップ",@"Standard: Volume Up"),T(@"標準：音量ダウン",@"Standard: Volume Down"),T(@"標準：前の曲",@"Standard: Previous Track"),T(@"標準：次の曲",@"Standard: Next Track"),T(@"標準：再生／停止",@"Standard: Play / Pause"),T(@"標準：MENU（OS依存）",@"Standard: MENU (OS dependent)")]; // 各ボタンの標準動作名です。
    return @{@"code":@(StandardCode),@"flags":@0,@"name":names[row]}; // 既存の保存形式を使って標準動作を記録します。
} // 標準設定の生成を閉じます。

- (BOOL)allStandard { // すべてのボタンが標準か確認します。
    for (NSDictionary *mapping in self.mappings) { // 全設定を確認します。
        if ([mapping[@"code"] integerValue] != StandardCode) return NO; // 一つでも変換があれば標準のみではありません。
    } // 全設定の確認を終了します。
    return YES; // 全ボタンが標準動作です。
} // 標準設定の確認を閉じます。

- (void)useStandard:(NSButton *)sender { // 指定ボタンを標準動作へ変更します。
    [self selectRow:sender.tag]; // 図と一覧でこのボタンを強調します。
    [self releaseKey]; // 押し下げを解放します。
    self.recording=-1; // キー登録を中止します。
    self.learning=-1; // IR学習を中止します。
    self.mappings[sender.tag]=[self standardMappingForRow:sender.tag]; // 選んだボタンを標準動作に変更します。
    [self save]; // 変更内容を保存します。
    [self refreshKeys]; // 変更を表示します。
    if ([self allStandard] && (self.running || self.pendingStart)) [self stop]; // 全標準なら排他アクセスを解放してmacOSに任せます。
    [self updateStatus]; // 接続状態を表示します。
    if (sender.tag==5 && ![self allStandard]) [self log:T(@"MENU：排他変換中には標準MENUを再現できません。全標準または停止時はmacOS本来の動作です。",@"MENU: Native MENU cannot be reproduced in exclusive mode. Stop mapping or choose All Standard for native behavior.")]; // MENUの制約を知らせます。
} // 標準動作への変更を閉じます。

- (void)useEject:(NSButton *)sender { // 指定したボタンにCD取り出しを割り当てます。
    [self selectRow:sender.tag]; // 図と一覧でこのボタンを強調します。
    [self releaseKey]; // 送信中のキーを解放します。
    self.recording=-1; // キー登録を中止します。
    self.learning=-1; // IR学習を中止します。
    self.mappings[sender.tag]=@{@"code":@(EjectCode),@"flags":@0,@"name":T(@"⏏ CD/DVD取り出し",@"⏏ Eject CD/DVD")}; // 光学ドライブの取り出し動作を保存します。
    [self save]; // 変更を永続保存します。
    [self refreshKeys]; // 設定一覧を更新します。
    [self updateStatus]; // 変換の状態を表示します。
    [self log:[NSString stringWithFormat:T(@"%@ にCD/DVD取り出しを設定しました。",@"Assigned disc eject to %@."),self.names[sender.tag]]]; // 設定完了を記録します。
} // CD取り出し割り当てを終了します。

- (void)ejectDisc { // 光学ディスク専用の安全な取り出し処理です。
    NSTimeInterval now=[NSProcessInfo processInfo].systemUptime; // 現在の単調増加時刻を取得します。
    if (self.ejectTask || (self.lastEjectAt>0 && now-self.lastEjectAt<2.0)) return; // 実行中や2秒以内の重複取り出しを無視します。
    self.lastEjectAt=now; // 直前の取り出し操作時刻を記録します。
    NSTask *task=[[NSTask alloc] init]; // macOS標準コマンドの実行用タスクを作ります。
    task.executableURL=[NSURL fileURLWithPath:@"/usr/bin/drutil"]; // 光学ディスク専用の標準ユーティリティを指定します。
    task.arguments=@[@"tray",@"eject"]; // 強制取り出しや消去ではなく通常の取り出しだけを実行します。
    task.standardOutput=[NSFileHandle fileHandleWithNullDevice]; // 不要な標準出力を捨てます。
    task.standardError=[NSFileHandle fileHandleWithNullDevice]; // 終了コードでエラーを判定します。
    __weak Mapper *weakSelf=self; // タスクがアプリを循環参照しないようにします。
    task.terminationHandler=^(NSTask *finished) { // 外部コマンドの終了を非同期に受け取ります。
        dispatch_async(dispatch_get_main_queue(),^{ // GUIの更新をメインスレッドに移します。
            Mapper *strongSelf=weakSelf; // アプリが存在するか確認します。
            if (!strongSelf) return; // アプリ終了後の画面更新を防ぎます。
            if (strongSelf.ejectTask==finished) strongSelf.ejectTask=nil; // 完了したタスクを解放します。
            if (finished.terminationReason==NSTaskTerminationReasonExit && finished.terminationStatus==0) { // コマンドの正常終了を確認します。
                [strongSelf log:T(@"CD/DVD：取り出しコマンドが正常終了しました。",@"CD/DVD: Eject command completed.")]; // コマンドの結果を通知します。
            } else { // ドライブ未接続や使用中などで失敗した場合です。
                [strongSelf log:[NSString stringWithFormat:T(@"CD/DVD取り出し失敗（%d）：ドライブやディスクの使用状況を確認してください。",@"CD/DVD eject failed (%d). Check the drive and disc usage."),finished.terminationStatus]]; // 失敗をログに表示します。
            } // 終了結果の判定を閉じます。
        }); // GUI更新の処理を閉じます。
    }; // タスク終了時の処理を登録します。
    self.ejectTask=task; // 実行中のタスクを保持します。
    NSError *error=nil; // 起動エラーを受け取る変数です。
    if (![task launchAndReturnError:&error]) { // コマンドを非同期に開始します。
        self.ejectTask=nil; // 起動失敗時にタスクを破棄します。
        [self log:[NSString stringWithFormat:T(@"CD/DVD取り出しを開始できません：%@",@"Unable to start disc eject: %@"),error.localizedDescription ?: T(@"不明なエラー",@"Unknown error")]]; // 起動できなかった理由を表示します。
        return; // 起動失敗時は処理を終了します。
    } // コマンドの起動確認を閉じます。
    [self log:T(@"CD/DVD：通常の取り出しを要求しました。",@"CD/DVD: Requested normal eject.")]; // 実行開始を記録します。
} // CD取り出し処理を終了します。

- (void)allNative:(id)sender { // 全リモコンボタンをmacOSの標準動作に戻します。
    [self releaseKey]; // 送信中のキーを解放します。
    self.recording=-1; // キー登録を中止します。
    self.learning=-1; // IR学習を中止します。
    for (NSInteger i=0;i<ButtonCount;i++) self.mappings[i]=[self standardMappingForRow:i]; // 全ボタンに標準動作を設定します。
    if (self.running || self.pendingStart) [self stop]; // IR受信機を解放し待機を解除してmacOSへ返します。
    [self save]; // 新しい設定を保存します。
    [self refreshKeys]; // 設定一覧を更新します。
    [self updateStatus]; // macOSに任せている状態を表示します。
    [self log:T(@"全ボタン標準：macOSがリモコンを直接処理します。",@"All Standard: macOS handles the remote directly.")]; // 標準動作への復帰を通知します。
} // 全標準への変更を閉じます。

- (void)reset:(id)sender { // 初期キー設定へ戻します。
    [self releaseKey]; // キーの押し下げを解除します。
    self.recording = -1; // 登録状態を解除します。
    self.learning = -1; // IR学習も中止します。
    self.mappings = [[self defaults] mutableCopy]; // 初期割り当てを復元します。
    [self save]; // 設定を保存します。
    [self refreshKeys]; // 表示を更新します。
    [self updateStatus]; // 現在の動作状態を反映します。
} // 初期化処理を閉じます。

- (void)learn:(NSButton *)sender { // 未判定のIR信号を登録します。
    [self selectRow:sender.tag]; // 図と一覧でこのボタンを強調します。
    if (!self.running) { [self log:T(@"IR学習の前に変換を開始してください。",@"Start mapping before learning IR.")]; return; } // 未接続時は学習できません。
    [self releaseKey]; // キーを解放します。
    self.recording = -1; // キー登録を終了します。
    [self refreshKeys]; // 登録表示を戻します。
    self.learning = sender.tag; // 学習したいリモコンボタンを指定します。
    self.status.stringValue = [NSString stringWithFormat:T(@"IR学習中：リモコンの %@ を短く押してください",@"Learning IR: briefly press %@ on the remote."), self.names[sender.tag]]; // 操作を案内します。
} // 学習開始を閉じます。

- (void)clearLearning:(id)sender { // 学習済みIR信号を初期化します。
    [self releaseKey]; // 押しているキーを解放します。
    self.learning = -1; // 学習を中止します。
    [self.learned removeAllObjects]; // 追加のIR信号を削除します。
    [self save]; // 初期状態を保存します。
    [self log:T(@"IR学習を消去しました。",@"Learned IR signals cleared.")]; // 完了を知らせます。
    [self updateStatus]; // 接続状況を復元します。
} // 学習初期化処理を閉じます。

- (void)updateStatus { // 受信機の動作状態を表示します。
    self.status.stringValue = !self.running ? ([self allStandard] ? T(@"全ボタン標準 — macOSが直接処理",@"All Standard — handled by macOS") : T(@"停止中 — macOSの標準動作",@"Stopped — native macOS behavior")) : (self.shared ? T(@"受信中（共有：標準入力もmacOSへ届きます）",@"Receiving (shared: native commands may also be sent)") : T(@"受信中（排他：設定されたキー・標準メディア動作を送信）",@"Receiving (exclusive: assigned keys and media actions)")); // 現在の接続状態を通知します。
    if (self.pendingStart) self.status.stringValue=T(@"変換開始待ち — アクセシビリティを許可してください",@"Waiting to start — grant Accessibility permission"); // 権限待ちを明示します。
    self.startButton.title = self.pendingStart ? T(@"待機を解除",@"Cancel Waiting") : (self.running ? T(@"変換を停止",@"Stop Mapping") : T(@"変換を開始",@"Start Mapping")); // 開始・停止の表示を更新します。
    NSString *menuState=self.pendingStart ? T(@"アクセシビリティ許可待ち",@"Waiting for Accessibility") : (self.running ? T(@"変換中",@"Mapping active") : T(@"停止中",@"Stopped")); // メニューバーの状態を翻訳します。
    self.statusItem.button.title=@""; // IRなどの状態文字は表示しません。
    self.statusItem.button.image=A1156StatusIcon(self.running,self.pendingStart); // リモコンマークと小さな状態目印だけを更新します。
    self.statusItem.button.toolTip=[NSString stringWithFormat:@"Apple Remote Mapper — %@",menuState]; // カーソルを合わせると現在の状態を確認できます。
    [self.statusItem.button setAccessibilityLabel:self.statusItem.button.toolTip]; // VoiceOverでも状態を確認できます。
    [self.statusItem.menu itemAtIndex:0].title=menuState; // メニューを開くと現在の状態を文字でも確認できます。
} // 状態反映を閉じます。

- (void)toggle:(id)sender { // 変換の開始と停止を切り替えます。
    if (self.running || self.pendingStart) [self stop]; else [self start]; // 現在の状態と逆の処理を行います。
} // 切り替え処理を閉じます。

- (IOHIDDeviceRef)findReceiver { // Appleの内蔵赤外線受信機を検索します。
    io_iterator_t iterator = IO_OBJECT_NULL; // IOKit列挙用オブジェクトです。
    kern_return_t result = IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching("AppleIRController"), &iterator); // AppleのIRドライバを直接検索します。
    if (result == KERN_SUCCESS) { // 検索が成功した場合です。
        io_service_t service; // ドライバサービスを受け取ります。
        while ((service = IOIteratorNext(iterator))) { // ドライバの一覧を走査します。
            IOHIDDeviceRef device = IOHIDDeviceCreate(kCFAllocatorDefault,service); // HIDデバイスを生成します。
            IOObjectRelease(service); // サービスの参照を解放します。
            if (device) { IOObjectRelease(iterator); return device; } // IRデバイスが見つかったら返します。
        } // 直接検索を終了します。
        IOObjectRelease(iterator); // 列挙オブジェクトを解放します。
    } // 直接検索の処理を閉じます。
    iterator = IO_OBJECT_NULL; // 列挙オブジェクトを初期化します。
    result = IOServiceGetMatchingServices(kIOMasterPortDefault,IOServiceMatching("IOHIDDevice"),&iterator); // 一般のHIDサービスからも探します。
    if (result != KERN_SUCCESS) return NULL; // 検索不能なら終了します。
    io_service_t service; // HIDサービスを受け取ります。
    while ((service = IOIteratorNext(iterator))) { // HID一覧を走査します。
        IOHIDDeviceRef device = IOHIDDeviceCreate(kCFAllocatorDefault,service); // デバイス情報を取得します。
        IOObjectRelease(service); // IOKitサービスを解放します。
        if (!device) continue; // 生成不能なデバイスは飛ばします。
        id vendor = (__bridge id)IOHIDDeviceGetProperty(device,CFSTR(kIOHIDVendorIDKey)); // ベンダーIDを読みます。
        id product = (__bridge id)IOHIDDeviceGetProperty(device,CFSTR(kIOHIDProductIDKey)); // 製品IDを読みます。
        if ([vendor isEqual:@0x05ac] && [product isEqual:@0x8242]) { IOObjectRelease(iterator); return device; } // ユーザーの内蔵受信機と一致したら返します。
        CFRelease(device); // 対象外デバイスを解放します。
    } // HIDサービスの走査を終了します。
    IOObjectRelease(iterator); // 列挙オブジェクトを解放します。
    return NULL; // 受信機がない場合です。
} // 受信機検索を閉じます。

- (void)start { // 受信機を開き、変換を開始します。
    if (self.running) return; // 二重に受信機を開かないようにします。
    self.pendingStart=NO; // 新たな開始操作に合わせて以前の待機を解除します。
    if ([self allStandard]) { [self updateStatus]; [self log:T(@"全ボタン標準のため変換は不要です。キー割り当てを変更してから開始できます。",@"All buttons are standard. Assign a custom action before starting.")]; return; } // 全標準時はmacOS本来の入力をそのまま利用します。
    if (!AXIsProcessTrusted()) { // アクセシビリティが許可されていない場合は受信機を占有しません。
        self.pendingStart=YES; // 許可後に自動開始できるよう待機します。
        [self updatePermission]; // 未許可状態を表示します。
        [self updateStatus]; // 変換待ちを表示します。
        [self log:T(@"アクセシビリティの許可を待っています。",@"Waiting for Accessibility permission.")]; // 変換が始まらない理由を知らせます。
        return; // macOSの標準操作を維持します。
    } // 権限チェックを終了します。
    self.receiver = [self findReceiver]; // IR受信機を検索します。
    if (!self.receiver) { self.status.stringValue = T(@"IR受信機が見つかりません",@"IR receiver not found"); [self log:T(@"AppleIRController / 05ac:8242 が見つかりません。",@"AppleIRController / 05ac:8242 not found.")]; return; } // 受信機がない場合は安全に終了します。
    IOReturn result = IOHIDDeviceOpen(self.receiver,kIOHIDOptionsTypeSeizeDevice); // 排他モードを最初に試します。
    self.shared = result != kIOReturnSuccess; // 排他アクセスの結果を記録します。
    if (self.shared) { [self log:[NSString stringWithFormat:T(@"排他アクセス失敗: 0x%08x。共有モードを試します。",@"Exclusive access failed: 0x%08x. Trying shared mode."),(unsigned)result]]; result = IOHIDDeviceOpen(self.receiver,kIOHIDOptionsTypeNone); } // 排他不可なら共有モードを試します。
    if (result != kIOReturnSuccess) { [self log:[NSString stringWithFormat:T(@"IR受信機を開けません: 0x%08x",@"Unable to open IR receiver: 0x%08x"),(unsigned)result]]; CFRelease(self.receiver); self.receiver=NULL; self.status.stringValue=T(@"受信機を開けません（権限を確認）",@"Cannot open receiver (check permissions)"); return; } // 失敗時の片付けをします。
    self.queue = IOHIDQueueCreate(kCFAllocatorDefault,self.receiver,64,kIOHIDOptionsTypeNone); // 入力キューを作ります。
    if (!self.queue) { [self log:T(@"IR入力キューを作成できません。",@"Unable to create IR input queue.")]; [self stop]; return; } // キュー生成失敗を処理します。
    CFArrayRef elements = IOHIDDeviceCopyMatchingElements(self.receiver,NULL,kIOHIDOptionsTypeNone); // 利用できるHID要素を列挙します。
    NSUInteger count=0; // 登録した要素数です。
    for (id item in (__bridge NSArray *)elements) { // 各HID要素を調べます。
        IOHIDElementRef element = (__bridge IOHIDElementRef)item; // HID要素に変換します。
        IOHIDElementType type = IOHIDElementGetType(element); // 要素の種類を取得します。
        if (type >= kIOHIDElementTypeInput_Misc && type <= kIOHIDElementTypeInput_ScanCodes) { IOHIDQueueAddElement(self.queue,element); count++; } // 入力要素だけをキューに登録します。
    } // 入力要素の列挙を終了します。
    if (elements) CFRelease(elements); // 列挙結果を解放します。
    if (count==0) { [self log:T(@"HID入力要素がありません。",@"No HID input elements.")]; [self stop]; return; } // 入力不可の場合は終了します。
    IOHIDQueueRegisterValueAvailableCallback(self.queue,QueueReady,(__bridge void *)self); // 値通知のコールバックを登録します。
    IOHIDQueueScheduleWithRunLoop(self.queue,CFRunLoopGetMain(),kCFRunLoopCommonModes); // GUIのメインループで入力を受けます。
    self.running = YES; // 変換を有効にします。
    IOHIDQueueStart(self.queue); // 受信を開始します。
    [self log:[NSString stringWithFormat:T(@"IR受信開始：入力要素 %lu 個",@"IR receiver started: %lu input elements"),(unsigned long)count]]; // 接続結果を表示します。
    [self updateStatus]; // UIの状態を反映します。
    [self updatePermission]; // 権限状態を確認します。
} // 開始処理を閉じます。

- (void)stop { // 受信と変換を停止します。
    self.running = NO; // 新しい変換を禁止します。
    self.pendingStart=NO; // 権限待ちも解除します。
    self.learning = -1; // IR学習を終了します。
    self.recording = -1; // キー登録を終了します。
    [self releaseKey]; // 押し下げ中のキーを必ず解放します。
    if (self.queue) { // キューが開いている場合です。
        IOHIDQueueStop(self.queue); // 入力キューを停止します。
        IOHIDQueueUnscheduleFromRunLoop(self.queue,CFRunLoopGetMain(),kCFRunLoopCommonModes); // メインループから除外します。
        CFRelease(self.queue); // キューを解放します。
        self.queue = NULL; // 無効な参照を消去します。
    } // キューの停止を終了します。
    if (self.receiver) { // 受信機が開いている場合です。
        IOHIDDeviceClose(self.receiver,kIOHIDOptionsTypeNone); // 受信機のアクセスを解放します。
        CFRelease(self.receiver); // 受信機オブジェクトを解放します。
        self.receiver = NULL; // 無効な参照を消去します。
    } // 受信機の停止を終了します。
    [self refreshKeys]; // 設定表示を戻します。
    [self updateStatus]; // 停止表示を反映します。
    [self log:T(@"IR変換を停止しました。",@"IR mapping stopped.")]; // 停止を記録します。
} // 停止処理を閉じます。

- (NSInteger)rowForPage:(uint32_t)page usage:(uint32_t)usage { // HID用途からボタンを判定します。
    NSString *signature = [NSString stringWithFormat:@"%x:%x",page,usage]; // 用途の識別文字列を作ります。
    NSNumber *learnedRow = self.learned[signature]; // 学習済みの割り当てを確認します。
    if (learnedRow && learnedRow.integerValue>=0 && learnedRow.integerValue<ButtonCount) return learnedRow.integerValue; // 学習済み設定を優先します。
    if (page == kHIDPage_Consumer) { // メディア関連のHID用途です。
        if (usage == kHIDUsage_Csmr_VolumeIncrement) return 0; // 音量＋です。
        if (usage == kHIDUsage_Csmr_VolumeDecrement) return 1; // 音量－です。
        if (usage == kHIDUsage_Csmr_Rewind || usage == 0xB6) return 2; // 左の長押しまたは前のトラックです。
        if (usage == kHIDUsage_Csmr_FastForward || usage == 0xB5) return 3; // 右の長押しまたは次のトラックです。
        if (usage == kHIDUsage_Csmr_PlayOrPause || usage == 0xB0) return 4; // 再生と停止です。
        if (usage == kHIDUsage_Csmr_Menu) return 5; // MENUの長押しです。
    } // メディア用途の判定を終了します。
    if (page == kHIDPage_GenericDesktop) { // システムメニューのHID用途です。
        if (usage == kHIDUsage_GD_SystemMenuLeft) return 2; // 左の短押しです。
        if (usage == kHIDUsage_GD_SystemMenuRight) return 3; // 右の短押しです。
        if (usage == kHIDUsage_GD_SystemMenu) return 4; // 白リモコンの中央ボタンです。
        if (usage == kHIDUsage_GD_SystemAppMenu) return 5; // MENUの短押しです。
    } // システムメニュー用途の判定を終了します。
    if (page == 0xFF01 && usage == 0x23) return 4; // 中央ボタンの長押しを処理します。
    return -1; // 未知の用途は自動変換しません。
} // HID用途の判定を閉じます。

- (void)receiveValue:(IOHIDValueRef)value { // IR受信機からの入力を処理します。
    if (!self.running) return; // 停止中の通知は無視します。
    IOHIDElementRef element = IOHIDValueGetElement(value); // 入力要素を取得します。
    uint32_t page = IOHIDElementGetUsagePage(element); // HID用途ページです。
    uint32_t usage = IOHIDElementGetUsage(element); // HID用途コードです。
    CFIndex integer = IOHIDValueGetIntegerValue(value); // 押下または解放の値を読みます。
    uint64_t signature = ((uint64_t)page << 32) | usage; // 押下・解放を対にする識別子です。
    [self log:[NSString stringWithFormat:@"IR page=%04x usage=%04x value=%ld",page,usage,(long)integer]]; // 診断に必要な信号を表示します。
    if (page==0x06 && usage==0x22) return; // リモコンIDの通知をボタンと誤認しないようにします。
    if (page==kHIDPage_GenericDesktop && (usage==kHIDUsage_GD_SystemMenuUp || usage==kHIDUsage_GD_SystemMenuDown)) return; // Catalinaでは音量信号と重複するため無視します。
    if (self.learning>=0 && integer>0) { // IR信号の学習中の場合です。
        if (IOHIDElementGetLogicalMax(element)!=1) return; // ボタン以外の多値データは学習しません。
        NSString *key=[NSString stringWithFormat:@"%x:%x",page,usage]; // 用途の文字列を作ります。
        NSInteger row=self.learning; // 学習対象を取得します。
        self.learned[key]=@(row); // 用途とボタン行を関連付けます。
        self.learning=-1; // 学習を終了します。
        [self save]; // 学習結果を保存します。
        [self log:[NSString stringWithFormat:T(@"IR学習完了：%@ → %@",@"IR learned: %@ → %@"),key,self.names[row]]]; // 学習結果を表示します。
        [self updateStatus]; // 接続状態を復元します。
        return; // 学習のための押下は変換しません。
    } // 学習処理を終了します。
    if (self.recording>=0 || self.learning>=0) return; // 設定中は自動キー送信を止めます。
    NSInteger row=[self rowForPage:page usage:usage]; // この信号から行番号を取得します。
    if (row<0) return; // 未知のボタンはログだけ残します。
    if (integer>0) { // 押下を受信した場合です。
        if (self.activeRow==row && !self.releaseTimer) { self.activeUsage=signature; return; } // 解放されていない同じ押下を二重送信しません。
        [self releaseKey]; // 前のキーを解放してから次を送信します。
        NSInteger code=[self.mappings[row][@"code"] integerValue]; // 割り当てられたキーコードを取得します。
        if (code==DisabledCode || (code==StandardCode && self.shared)) return; // 無効または共有モードの標準動作では入力を再送信しません。
        if (code==EjectCode) { [self ejectDisc]; return; } // CD取り出しはキー送信ではなく光学ドライブへの通常の取り出し要求を実行します。
        if (!AXIsProcessTrusted()) { [self updatePermission]; [self log:T(@"キー送信にはアクセシビリティの許可が必要です。",@"Accessibility permission is required for key output.")]; return; } // 権限がなければ入力しません。
        self.activeMedia=(code==StandardCode); // 標準メディア動作と通常キーを区別します。
        if (self.activeMedia) { // 本来の操作を選択した場合です。
            NSInteger media=[self mediaKeyForRow:row page:page usage:usage]; // 対応する標準メディアキーを求めます。
            if (media<0) { [self log:T(@"標準MENU：排他モードでは再現できません。",@"Native MENU cannot be reproduced in exclusive mode.")]; return; } // MENUには汎用の標準メディアキーがありません。
            self.activeKey=(CGKeyCode)media; // 標準メディアキーの番号を保持します。
            self.activeFlags=0; // 標準メディア動作には修飾キーを付けません。
        } else { // 任意キーへの割り当ての場合です。
            if (code<0 || code>127) return; // 不正なキーコードは送信しません。
            self.activeKey=(CGKeyCode)code; // キーボードの仮想キーを保持します。
            self.activeFlags=(CGEventFlags)[self.mappings[row][@"flags"] unsignedLongLongValue]; // 修飾キーを保持します。
        } // 出力種別の設定を終了します。
        self.activeRow=row; // 現在押しているボタンを記録します。
        self.activeUsage=signature; // 押下元のHID用途を保存します。
        self.pressedAt=[NSProcessInfo processInfo].systemUptime; // 押下時刻を覚えます。
        [self postKey:YES]; // キーダウンを送信します。
        self.safetyTimer=[NSTimer scheduledTimerWithTimeInterval:10 target:self selector:@selector(safetyRelease:) userInfo:nil repeats:NO]; // 万一に備え10秒でキーを解放します。
        [self log:[NSString stringWithFormat:@"%@ → %@",self.names[row],[self displayMapping:row]]]; // 変換の結果を表示します。
    } else if (integer==0 && self.activeRow==row && self.activeUsage==signature) { // 対応するボタンの解放を受信した場合です。
        NSTimeInterval age=[NSProcessInfo processInfo].systemUptime-self.pressedAt; // 押下継続時間を計算します。
        [self.releaseTimer invalidate]; // 既存の解放タイマーを消します。
        self.releaseTimer=[NSTimer scheduledTimerWithTimeInterval:MAX(0.001,0.08-age) target:self selector:@selector(safetyRelease:) userInfo:nil repeats:NO]; // ゲームが認識しやすいよう最短80ms押します。
    } // 押下・解放の処理を終了します。
} // HID受信処理を閉じます。

- (NSInteger)mediaKeyForRow:(NSInteger)row page:(uint32_t)page usage:(uint32_t)usage { // 標準のメディアキーを求めます。
    switch (row) { // リモコンボタンごとに判定します。
        case 0: return NX_KEYTYPE_SOUND_UP; // ＋は音量アップです。
        case 1: return NX_KEYTYPE_SOUND_DOWN; // －は音量ダウンです。
        case 2: return (page==kHIDPage_Consumer && usage==kHIDUsage_Csmr_Rewind) ? NX_KEYTYPE_REWIND : NX_KEYTYPE_PREVIOUS; // 左は前の曲、長押し時は巻き戻しです。
        case 3: return (page==kHIDPage_Consumer && usage==kHIDUsage_Csmr_FastForward) ? NX_KEYTYPE_FAST : NX_KEYTYPE_NEXT; // 右は次の曲、長押し時は早送りです。
        case 4: return NX_KEYTYPE_PLAY; // 中央は再生・一時停止です。
        default: return -1; // MENUに対応する一般的なmacOS標準メディアキーはありません。
    } // リモコンボタンの判定を終えます。
} // 標準キー判定を閉じます。

- (void)postKey:(BOOL)down { // 実際のキーボード・メディアイベントを送信します。
    if (self.activeMedia) { // 標準メディア操作の場合です。
        NSUInteger state=down ? 0x0A00 : 0x0B00; // メディアキーの押下または解放の状態です。
        NSInteger payload=((NSInteger)self.activeKey<<16)|(NSInteger)state; // メディアキー番号と状態をイベントに格納します。
        NSEvent *mediaEvent=[NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint modifierFlags:(NSEventModifierFlags)state timestamp:0 windowNumber:0 context:nil subtype:8 data1:payload data2:-1]; // macOSの補助メディアキーイベントを生成します。
        CGEventRef event=mediaEvent.CGEvent; // Core Graphicsの送信形式に変換します。
        if (event) CGEventPost(kCGHIDEventTap,event); // macOSへメディアキーを送信します。
        return; // 通常の文字キーは送信しません。
    } // 標準メディア操作の処理を閉じます。
    CGEventRef event=CGEventCreateKeyboardEvent(NULL,self.activeKey,down); // 押下または解放のイベントです。
    if (!event) return; // イベントを生成できなければ送信しません。
    CGEventSetFlags(event,self.activeFlags); // Commandなどの修飾キーを設定します。
    CGEventPost(kCGHIDEventTap,event); // 現在操作中のアプリにイベントを届けます。
    CFRelease(event); // イベントのメモリを解放します。
} // キーボードイベント処理を閉じます。

- (void)safetyRelease:(NSTimer *)timer { // タイマーによるキー解放処理です。
    [self releaseKey]; // 押し下げ中のキーを解放します。
} // タイマー処理を閉じます。

- (void)releaseKey { // 送信したキーを確実に解放します。
    [self.releaseTimer invalidate]; // 短押しタイマーを取り消します。
    self.releaseTimer=nil; // 古いタイマー参照を削除します。
    [self.safetyTimer invalidate]; // 安全タイマーを取り消します。
    self.safetyTimer=nil; // 古いタイマー参照を削除します。
    if (self.activeRow>=0) [self postKey:NO]; // キーが押されていればキーアップを送ります。
    self.activeRow=-1; // 押下状態を終了します。
    self.activeMedia=NO; // 出力種別を初期状態に戻します。
} // キー解放処理を終了します。

- (void)applicationWillTerminate:(NSNotification *)notification { // アプリ終了時の処理です。
    [self.permissionTimer invalidate]; // 権限を確認するタイマーを停止します。
    [self stop]; // 受信機とキーを解放します。
    if (self.keyboardMonitor) [NSEvent removeMonitor:self.keyboardMonitor]; // キー登録用の監視を解除します。
    [self save]; // 設定を保存します。
} // 終了時処理を閉じます。
@end // アプリクラスの実装を閉じます。

int main(int argc, const char *argv[]) { // アプリのエントリーポイントです。
    @autoreleasepool { // Objective-Cの一時オブジェクトを管理します。
        NSApplication *application=[NSApplication sharedApplication]; // macOSアプリを生成します。
        [application setActivationPolicy:NSApplicationActivationPolicyAccessory]; // Dockを非表示にするメニューバー常駐アプリです。
        Mapper *delegate=[[Mapper alloc] init]; // アプリの処理を生成します。
        application.delegate=delegate; // アプリのデリゲートを設定します。
        [application run]; // GUIのイベントループを開始します。
    } // 一時オブジェクトを解放します。
    return 0; // 正常終了します。
} // プログラムを終了します。

# AVKit UI Proxy 時間軸模型與微調指南

更新日期：2026-12-29
狀態：Active
Owner：SyncnextHybrid

## 1. 目的

本文定義 SyncnextHybrid `avKitProxy` route 的正式時間軸模型，並記錄 AVKit
UI Proxy 在 seek、pause、buffering、thumbnail 與實機驗收上的微調經驗。

本模型解決的核心問題是：AVKit UI、HLS Proxy Server 與 AetherEngine 都有
自己的時間與狀態，但三者不能同時爭奪播放權威。

以當前 source 與測試為準；本文保留跨時間軸 ownership 與手工驗收約束。
修改前先由事件時間線定位責任，不以補償狀態、延遲或 fallback 掩蓋問題。

## 2. Proxy 的實際組成

在 `avKitProxy` route 下：

- AVKit 綁定由 `HybridHLSTimelineProxy` 提供的有限本地 HLS `AVPlayer`；
- HLS playlist 提供完整 duration、連續 segment 與 AVKit transport UI；
- Proxy video track 在 item ready 後設為 `isEnabled = false`，避免 AVKit 產生
  preview thumbnail；
- AetherEngine 的 surface 安裝在 `AVPlayerViewController.contentOverlayView`，
  負責真正的影像呈現；
- AetherEngine 負責真正的媒體讀取、解碼、音訊與 buffer 材料；
- HLS Proxy Server 負責 AVKit 所看見的權威時間軸與等待狀態。

黑色 Proxy 媒體只是建立 AVKit transport contract 的載體，不是畫面來源，也
不是播放權威本身。

### 2.1 字幕呈現

`AetherPlayerView` 只承載影像；選取字幕後，AetherEngine 經 `subtitleCues`
提供解碼內容，由 Hybrid 的透明 `HybridSubtitleOverlayView` 在
`contentOverlayView` 上呈現。此字幕層同時適用 `nativeAVPlayer` 與
`avKitProxy`，不依賴 video surface 是否掛載。文字、rich-text 的顏色與強調、
ASS alignment／position 及 bitmap 的 canvas geometry 均由 decoded cue 交付。
未指定顏色的文字採用 Probe 的 B 樣式：實心白字，不帶 stroke attributes。
文字 layer 後方加黑色陰影，opacity 0.86、offset (0, 6)、radius 12，確保
淺色背景可讀，同時避免 attributed stroke 讓中文字形呈現空心／浮雕。樣式迭代用
`Examples/SubtitleStyleProbe`，直接編譯同一份正式 renderer 與固定 cue。

字幕比對使用 `engine.clock.sourceTime` 的 source PTS；不得用 AVKit UI／Proxy
timeline 取代。切軌、關閉字幕及 seek 清空的 cue 必須同步移除，暫停則保留當下
有效字幕。detach 移除字幕層。字幕繼續由既有 Subtitles 選單切換，本次不改變
既有語言選擇政策。此層只負責畫面內字幕，不代表已驗收 PiP／AirPlay 字幕。

原生遠端 HLS 不經上述 decoded cue，而由 AVPlayer 呈現所選 legible rendition。
插幀的 opaque picture 會遮住它，因此 `HybridNativeSubtitleOverlay` 被動接收
同一 item 的 `AVPlayerItemLegibleOutput`，僅在 picture mount 之上鏡像文字。
output 使用主佇列及原始 item time，不預先派送，也不抑制 AVPlayer 自己的字幕。
空字串與 seek flush 清空鏡像；item 替換重綁，停止插幀及 detach 移除鏡像。
鏡像沿用實心白字與陰影，不更改字幕選擇或保存另一套字幕偏好。

回歸入口為 `HybridSubtitlePresentationTests`（source PTS、重疊／過期 cue、
letterbox 與 canvas placement）及 tvOS 的 `HybridSubtitleOverlayViewTests`
（文字視圖、白字填色 raster、暫停／關閉、同 ID 切軌和圖像字幕）。兩者均屬
`SyncnextHybridTests`；原生測試須選定可用的 tvOS Simulator 執行。

### 2.2 來源音軌選單

Hybrid 的 Audio 選單使用引擎完整 `audioTracks`，同時適用 `nativeAVPlayer`
與 `avKitProxy`。原生 loopback 的 AVKit audible group 只描述當前轉送音軌，
不能代表來源完整音軌數量。Audio 選單保留喇叭圖示，讓 AVKit 工具列呈現入口；
標題以來源順序編號、原名稱及已知聲道數區分同名軌，action identifier 綁定
原始 stream ID。重新建立選單後仍保留這些資訊，勾選以引擎確認的已選 ID 為準。

`SYNCNEXT_HYBRID_AUDIO_SELECTION` 的 `menu-invoked`、`requested` 與
`revision-changed` 區分使用者 action、轉交請求與引擎選擇變更，不以點擊成功
宣稱已完成切軌。來源只有 `zho` 時沿用原標記，不猜測國語、粵語或台配。
App 的 `AudioTrackDiagnosis` case 使用同一 ISO 與正式選單 actions 驗證多音軌
切換、generation、勾選及切換後進度；工具列的實際可見性另由書房電視畫面核對。

## 3. 三個時間軸的責任

進階資訊由 `HybridPlaybackSnapshot.diagnostics` 傳遞實際媒體讀數：影片尺寸
來自 Aether 的 source video dimensions，平均碼率來自
`liveTelemetry.averageBitrateMbps`，宣告影片碼率獨立來自
`sourceVideoBitrate`（bits/s 轉為 Mbps），緩衝秒數為同一播放時間軸上的
`max(0, bufferedPosition - currentTime)`。原始 `sourceTime` 仍供字幕對齊，
在 Blu-ray 等來源可以帶有非零 PTS 起點。尺寸、telemetry 與 buffer 更新會重新
發布 snapshot；這些讀數不改寫 Proxy 的 playhead、rate 或 seek generation。
App 的 proxy 面板不得讀黑色 Proxy item 的尺寸、access log 或 loaded ranges。
未量到／非有限讀數保留 unavailable；下載速度仍由 App 的網絡監視器獨立量測。
依使用者指定，面板碼率共用同一欄，`diagnostics.bitrateMbps` 優先選擇量測
平均碼率，平均值不可用時才顯示影片宣告碼率；兩者皆不可用才顯示「—」。
UI 只保留既有 SF Symbol 與數值，不增加文字標題。當前上游在部分 software
播放中仍可能發布 nil 平均碼率，以及與 currentTime 相同的 buffer frontier，
緩衝欄應如實顯示 0，而非使用 Proxy item 的讀數。

| 時間軸 | 速度與角色 | 責任 | 不應負責 |
|---|---|---|---|
| AVKit UI | 最快的使用者操作入口 | 接收 seek、play、pause；展示 HLS 狀態 | 自行維護 Aether buffer 或 Proxy authority |
| HLS Proxy Server | 次快、但為權威 | duration、playhead、rate、seek generation、`waitingToPlay`、segment 供應 | 優化、合併或猜測使用者操作 |
| AetherEngine | 實際畫面落點的來源 | 執行 transport 命令、提供本次定位的呈現位置與 buffer 材料 | 以一般 playing/paused/seeking 狀態覆寫 Server 時間軸 |

### 3.1 權威不等於所有事件都由權威層開始

HLS Proxy Server 是權威，表示它定義 AVKit 最終可觀察的時間、rate、generation
與等待狀態；不表示每次使用者操作都必須等待 Server 事件再向下游轉發。

AVKit UI 比 HLS request/response 更早知道使用者最終選定的 seek target。為了
保持 UI 跟手，AVKit seek 使用一條明確且受限的快速通道，但仍共用 Server
建立的同一個 generation。

### 3.2 Aether 可以反向影響 Server 的例外

AetherEngine 可透過以下訊號影響 HLS Proxy。

- 程式式 `.position` 對應的 `SeekEvent.landed(renderedTime:)` 可以在當代
  acknowledge 時修正一次 playhead。這個時間已扣除來源 PTS 原點。
- AVKit 的 `.position` 若吸附到其他位置，同代回應只登記落點。兩端復播且
  時鐘連續前進後，Server 才採用當下的呈現時間，連同供片窗口對齊一次。
- loading、rebuffering、stalled 及軟解預捲持有時鐘（`isClockHeld`）：暫停
  供片並投影為 `waitingToPlay`；
- ended：投影為 ended；
- error：投影為 failed。

Aether 的一般 playing、paused、seeking 只是 Server 命令的結果，不能反向改寫
Server 的 rate、playhead 或 seek generation。

## 4. AVKit Seek 快速通道

### 4.1 正式流程

```text
使用者暫停、移動 AVKit 滑桿、確認復播（或在播放中按方向鍵跳轉）
  -> timeToSeekAfterUserNavigatedFrom
       -> HLS Proxy 同時接受目標、復播速率與權威 generation，進入 waitingToPlay
       -> 同一個 AVKit callback 直接把 seek 發送給 AetherEngine
  -> AVKit 對 Proxy AVPlayer 執行 client seek
  -> HLS Proxy 暫扣新供應的目標 segment，等待相同 generation 的 Aether 回應
  -> AetherEngine 回報實際落點，普通定位允許關鍵幀吸附
  -> HLS Proxy acknowledge generation 並恢復 segment 供應
  -> Server 收齊本代 Aether 回應與落點證據後解除 seek 等待：
       本代 HTTP segment resolved，或已完成 client seek 的實際快取落點
  -> HLS Proxy 依權威 rate 決定 Aether 應恢復 Play 或維持 Pause
  -> AVKit 自動離開 waitingToPlay
  -> 若落點有變，等同代 client 定位完成，AVPlayer 和呈現時鐘都恢復前進
       -> 以當下的呈現時間校正 Server 和 HLS 窗口，必要時只校正 AVPlayer 一次
```

### 4.2 為何使用 `timeToSeekAfterUserNavigatedFrom`

`AVPlayerViewControllerDelegate` 的
`timeToSeekAfterUserNavigatedFrom:to:` 是 AVKit 在真正執行 client seek 前，同步
詢問最終 target 的入口。此時：

- 使用者已確認在目標位置恢復播放；
- AVKit 尚未開始請求目的地 HLS segment；
- Hybrid 可以先建立 Server generation；
- Aether 可以立即開始相同 target 的 seek。

這比 `willResumePlaybackAfterUserNavigatedFrom:to:` 更早，也不需要從 HLS segment
demand 反推使用者意圖。

### 4.3 特殊快速通道的限制

AVKit UI seek 呼叫 `prepareSeek(..., emitsSeekRequest: false)`：

1. Server 仍建立 generation、移動權威 demand window 並發布
   `waitingToPlay`；
2. 但不再產生 `.seekRequested` 事件反射回 `HybridPlaybackSession`；
3. `HybridPlaybackSession` 直接以同一 generation 呼叫 Aether seek；
4. Aether 回應仍必須由 Server acknowledge，不能繞過權威 gate。

這條路徑讓 AVKit 直接提交操作，Server 仍擁有 seek generation 與復播速率。

程式式 `HybridPlaybackSession.seek(to:)` 走 Server 的 `.seekRequested` 路徑。
兩條入口共用 generation 與 acknowledge 的規則。

#### 同一代的落點與兩種定位時序

普通 `.position` 允許 dav1d 選擇鄰近關鍵幀。Server 先保留請求位置和
generation。Hybrid 在送出唯一一次 Aether seek 前訂閱 `seekEvents`，
從 `.programmatic`、相同 target 的 `.began` 取得 ID，只使用同一 ID 的
`.landed(renderedTime:)`。例如每兩秒一個關鍵幀的測試片，要求 7 秒可能
落在 6 秒，要求 7.4 秒則可能落在 8 秒。是否吸附及落點由解碼器決定。

這裡的 `.programmatic` 是 Hybrid 呼叫 Aether 公開 API 時產生的事件來源。
使用者操作的入口由 `HybridProxyNavigation.origin` 區分。AVKit 與程式式
定位都要核對落點事件，不能從 AVPlayer 顯示時間推斷解碼器的選擇。

程式式定位收到當代回應時，Server 先更新權威 playhead，再於解除供片等待前同步
HLS 供應窗口。此時才向 AVPlayer 發送一次零容差 seek，目的地為該落點。
等待解除仍須本代落點附近的 HTTP segment 或已完成的快取定位證據。
先前位置的證據失效。新一代、停止或路由切換會使舊回應失效。
播放速率及暫停意圖由 Server 保留，穩定性觀測也改用已接受的位置。

拒絕、停滯、缺少確認或落點超出有效範圍時，當代定位明確失敗，解除
等待中的 HLS 請求並回報錯誤。禁止用意圖位置、一般 `currentTime` 取樣
或帶原點的 `sourceTime` 補一個成功落點。

AVKit 已接手 client 定位，Server 因而保留使用者所選位置、對應的供片窗口
和同代快取證據。Aether 回應可以先於或晚於 `willResume`。兩者都不能
單獨觸發校正。若此時改到另一個關鍵幀，原本的 HTTP 或快取落點可能
無法再解除等待。

AVKit 導航提交把選定的 `AVPlayer.defaultRate` 與目標寫入同一代 Server seek。
拖曳前後觀察到的 `AVPlayer.rate` 反映 client 當時的狀態。這次導航的復播意圖由
AVKit delegate 提交。
Aether 收到的第一個操作是 seek，同代落點被接受後才按當時的權威速率復播。
程式式定位沿用既有播放／暫停意圖。導航提交後的明確暫停仍可改寫權威速率，
片尾落點照常停在片尾。

### 4.4 `willResumePlaybackAfterUserNavigatedFrom` 的責任

此 callback 是 AVKit client seek 已完成的觀測點。與程式式 seek completion
共用同一入口，向 Server 轉交 generation、實際 client 位置與 `loadedTimeRanges`；
是否足以確認快取落點由 Server 判定。它不得：

- 再建立一次 Server seek；
- 再向 Aether 發送 seek；
- 強制 Play；
- 直接清除或偽造 `waitingToPlay`。

`seek(to:)` 返回表示 renderer 操作已回應，AVPlayer 可能仍在定位。
暫停中的關鍵幀落點可能尚無前向材料；明確 Play 後才有材料讓 client 完成定位。
正式播放控制須允許使用者在 client 完成前按播放。

需要立即回傳 AVPlayer 資訊的 HTTP 控制入口選用
`seek(to:intent:waitForProxyClient:)`，等待同代 client 完成才讀取位置。
取代、取消、停止或換路由會結束等待。程式式 client completion 只由
AVPlayer 的 seek 回呼確認，AVKit 的 `willResume` 只可完成 AVKit 自己的導航。

#### 復播後對齊吸附落點

按鍵、滑桿、焦點和確認復播都交由 AVKit 處理。Hybrid 不攔截或觀察遙控器
按鍵，不回傳 `oldTime` 來撤銷選點，也不從 `willResume` 強制播放。

若吸附改變了落點，等同代 Aether 和 client 定位都結束、Server 及兩端在播放、
renderer 結束預捲，再於既有的 Server 更新取樣。AVPlayer 須到達選點，
呈現時鐘須到達實際落點。兩者各自連續向前，才按當下的呈現時間對齊。
軟解時鐘先扣除來源原點。已播放的時間要保留，不能把播放進度倒回關鍵幀。
暫停、等待及時鐘停頓會中斷連續取樣。新導航取代舊代，舊回應不能再校正。
校正不產生新 generation、不重送 Aether seek、不重綁播放器。

Server 的 playhead 與供片窗口一同更新。AVPlayer 相對呈現時間的差距達
0.25 秒時，向同一載體送一次零容差定位，目標為該筆呈現時間，保留原速率。
書房電視的 HLS 載體重新定位會消耗約四分之一秒，對較小偏差再次定位
可能擴大誤差。兩者都在播放後才做這個判定。這個門檻與第 5.2 節的
等待後落後修復各自獨立。

### 4.5 片尾 seek、完成與重播

`seek(to:intent:)` 的預設 `.position` 表示定位；`.automaticSkip` 表示跳過
已辨識片段。兩者共用 generation、Aether 回應與 Server acknowledge，不從
相同的 target 猜測使用者意圖。App 的 fingerprint 自動跳過傳入
`.automaticSkip`；一般定位與歷史進度保持 `.position`。

只有 `.automaticSkip` 以公開 `seek(to:exact: true)` 保留辨識出的跳段邊界。
AVKit 前後跳轉、程式式 `.position` 與 native route 的一般定位均使用
`exact: false`。一般定位在片尾停住，不會觸發自動完成。

AetherEngine #164 將有限 VOD 結尾前 0.5 秒視為片尾，該位置的 `play()`
會自行 seek 到 0。Hybrid 以相同既有容差集中判定，回歸測試直接比對 pinned
Aether 的判定；不把 seek target 任意往前挪動。

恢復播放前也檢查 Aether 實際落點；當請求位置尚未進入片尾、實際落點已進入
片尾時，一樣暫停兩端，但不把原先的中段跳過升格為播放完成。

- 手動定位到片尾：實際暫停 Aether 與 Proxy，Server rate 歸零，維持可回拖的
  `.paused`；seek 返回後不發送 `engine.play()`。
- 自動跳過到片尾：將 target 正規化為已知 duration，暫停兩端，Server 在同一
  generation 完成並發布 `.ended`，由 App 既有播畢流程決定下一集或退出。
- 明確 `replay()` 或片尾的 Play：先由 Server 建立回到 0 的新 navigation，
  再接受 Aether 落點並按 Server 當下 rate 恢復。Aether 已 organic `.ended`
  時，先以既有 API 重開同一 session；失敗明確回報，不另換來源或重試。
- 導航期間的 Play／速度只更新當下意圖；Pause 可覆寫重播。後來的 seek 或
  Pause 會取消尚未開始的 queued replay，舊 generation 不可完成新操作。

實機 AVPlayer 在 seek 中也可能回寫 `rate=1`，不能當作新的 Play／重播意圖。
Hybrid 分開追蹤 renderer navigation 與 AVPlayer client seek；client seek 完成
前的 rate observation 不改寫 Server。當前 generation 的 client completion
再把 Server 的既有 rate 套回 AVPlayer，避免 seek 內部延遲回寫覆蓋片尾暫停。

正常 seek 回應後恢復播放與明確重播分開處理。`setRate` 在 paused renderer
只記住速度，因此中段恢復先設定速度再 Play；片尾落點不執行 Play。Aether
的一般時鐘讀值仍不能反向覆寫 Server playhead。

Native route 同樣套用片尾意圖與完成投影，保留 Aether 原生 seek 的中段
transport 行為；播放錯誤優先於片尾狀態。

## 5. `waitingToPlay` 與視覺一致性

AVKit 的 transport UI 只能從它自己的 `AVPlayer`／HLS 狀態推導。Proxy 應透過
真實的 HLS 供應 gate 表達等待：

- seek 建立 pending generation；
- Aether 回應後，等預捲放開時鐘，再按目前播放位置與連續緩衝上界供應
  segment；
- AVPlayer 自然進入 `waitingToPlayAtSpecifiedRate`；
- AVKit 自然顯示等待指示；
- segment 可用後，AVKit 自然恢復播放。

不得在 App layer 偽造一套與 AVPlayer 不一致的 waiting state。

材料上界使用 `max(bufferedPosition, currentTime)`，與 HLS segment 共用播放
時間軸。Blu-ray 的 `sourceTime` 可帶 600 秒 PTS 偏移，仍供字幕同步。材料覆蓋
Server 播放位置且預捲已釋放時，Proxy 可供應三秒窗口內的載體分片。若 Server
在兩次取樣之間已追上緩衝上界，則以同次取樣的 renderer 播放位置檢查是否仍有
前向材料，並將供片窗口限制在兩個位置中較早者起算的三秒內。此條件只適用於
正在播放、未 seek 且時鐘未被持有的 renderer。新 seek 清除先前的取樣。
Server 的 playhead 與 rate 不受影響。進階資訊仍顯示實際的前置緩衝。

AVPlayer 已持有的載體分片不會重新經過 HTTP gate。此時 Server 另接受已完成
client seek 的落點證據：目前 generation、實際位置仍在既有的一個分片落點窗口內，
而且 `loadedTimeRanges` 覆蓋該位置。它仍須等到同 generation 的 Aether 回應，
兩個事件可任意先後；舊代證據、未載入區域或錯誤位置不能解除等待。
確認只解除 Server 的 pending seek，不抄寫 AVPlayer 時間、不偽造 resolved
segment、不改 rate，也不越過 material 的 waiting／failed／ended 狀態。

### 5.1 重複 seek 命中載體快取（Hybrid #1）

[Hybrid #1](https://github.com/qoli/SyncnextHybrid/issues/1) 的原始問題（2026-11-05 確認）：
AVPlayer 已快取目標附近的 Proxy 分片時，連續 seek 到相同位置可能令影片繼續
前進，但 AVKit 控制列停住並顯示等待。相同 App／Hybrid authority 與 AV1 軟解
fixture 在 tvOS 26.6.1 HDMI 實機的 Aether 7.52.0、7.56.0 都可重現；單次 seek
及不同目標對照通過，因此不能將此結果歸因為 7.56 新增回歸。

每次 seek 都建立新 generation 並清空 resolved segments；pending landing 只接受
目前 generation、目標附近一個分片內的新請求。AVPlayer 重用快取後可能不再請求
這個窗口，較遠的新請求又不能確認落點，令 authority 維持 `waitingToPlay`。
後續供應受凍結的 authority playhead 加 3 秒限制，形成循環等待。原先 client seek
completion 只恢復 rate，未向 Server 確認 cached landing。

實機同位置快取 case 觀察 10 秒，7.52 renderer／AVKit 分別前進 10.500／0.228 秒，
7.56 為 10.250／0.526 秒。原始連續 seek 情境受快取時序影響，偶爾通過不代表修復。
修復由 Server 處理上節定義的 cached landing，並保留 engine acknowledge 與
stale-generation 拒絕；供應窗口及 clock authority 不變。回歸入口為
`HybridHLSProxyCachedSeekTests`（事件先後、舊代拒絕、缺少快取、暫停及片尾），
及 App `ProxySeekCause` 的 `original`／`repeat`／`single`／`distinct`／`sequence`
實機 case；`sequence` 以 `--proxy-seek-targets` 接收明確目標，不改原有進度斷言。
上游版本對照與原始失敗由上述 issue 追蹤；本次修復只在 Hybrid，不新增 upstream Patch。

2026-11-05 書房電視 tvOS 26.6.1 實測：同位置快取 seek 的控制列在 10 秒內
由修復前的 0.528 秒提升至 9.119 秒，renderer 同期前進 10.250 秒；原有
「兩端至少前進 8 秒」斷言不變。原始連續 seek、單次／不同位置對照、短片六步
及 20 分鐘 AV1 的六步前後 seek 均通過；長片涵蓋向前逾 15 分鐘、向後逾
10 分鐘及同位置重複定位，每步另驗暫停意圖與 8／10 秒進度。native H.264／PGS、
音訊 tap、fingerprint PCM 及停止回歸亦通過。完整 Hybrid 測試 173 項（4 項外部
fixture 略過）、Device／Simulator 建置通過。AirPlay 未驗，不由時鐘或 PCM
推定實際可聞輸出。原始失敗、驗收順序修正與本輪 Log／報告留在私人 artifacts。

### 5.2 連續後退後的 AVPlayer 等待與校正

本節處理已經完成落點對齊後，載體因另一次 HLS 等待而持續落後的情形。
第 4.4 節的吸附校正仍在等待復播時，不能同時啟動這條路徑。

每次後退 10 秒都會開啟新的 generation。即使雙方落點相同，AVPlayer 也可能
在等候下一段 HLS 時停住，讓持續播放的畫面超前。驗收需要同時比較 AVPlayer
時間與畫面時鐘，僅檢查兩端各自能前進無法發現固定偏差。

Hybrid 在 Server 既有的狀態更新中觀察 client。Aether 回應時，呈現時鐘
仍可能停在舊位置，或先停在目標，預捲後再由較早的時間起跑。前一次恢復
播放的通知也可能在下一次請求後才抵達。因此定位回應、速率通知和單一
時間讀值都不足以證明呈現時鐘已穩定。

每次導航先丟棄舊的校正記錄。只接受當代 Aether 回應，在 Server 正在播放、
同代兩端均已完成定位且 renderer 未持有時鐘時，觀察播放軸上的實際呈現
時間。軟解讀取運行中的 timebase 並扣除來源原點。連續兩筆有效取樣須各自
距 Server 不超過 0.5 秒，後一筆須向前且已到達或越過本次接受的落點。這項判定
只限制載體的自動校正，不阻擋 seek 回應、播放恢復或 HLS 供片，也不回寫
Server 的 playhead。首次導航前維持原有的 client 等待判定。

AVPlayer 從等待恢復播放後，若仍落後 Server 超過 0.5 秒，且相隔至少
0.25 秒的穩定取樣持續確認落後，僅將載體 AVPlayer 定位到當下的 Server
時間一次。時鐘未穩定時可記住本次 client 等待，但不累計確認時間。校正
不發送 Aether seek、不新增 generation，也不改變播放速率。校正引發的等待
不能重複觸發校正，須先恢復同步才可處理下一次獨立等待。暫停、路由變更
或新導航會清除先前的判斷。

以 `client-correction-began`／`client-correction-completed` 核對同一代的
校正。開始時的 `presentationTime`、`clientTime` 與 `target` 分別是呈現、
載體及 Server 時間。完成回呼只代表 AVPlayer 定位結果，仍須確認其後
持續播放的時間差。
單元測試入口為 `HybridProxyClientRecoveryTests`、`HybridHLSProxyPlaylistTests`
及 `HybridSeekTransportTests`。

## 6. 已證明錯誤的方案

### 6.1 等到 `willResume` 才通知 Aether

此時 AVKit 已開始向 HLS Proxy 請求目標 segment，但 Aether 尚未收到 seek。
Server 等 Aether、AVKit 等 Server，會形成循環等待或數秒延遲。

### 6.2 Seek 前先 Pause Aether

Pause 會混淆「使用者暫停」與「seek 過渡」兩種 transport intent，也可能使
Aether 不再產生預期的恢復事件，最終造成無限 `waitingToPlay`。

程式式 seek 沿用 Server 的權威 rate。AVKit 導航提交會寫入使用者選定的復播速率。
兩條路徑先送出 seek。Aether 返回後，由 Server 當前 rate 決定恢復 Play 或維持 Pause。

### 6.3 建立凍結畫面

凍結畫面只是在掩蓋事件從錯誤層開始造成的延遲。快速通道建立後，AVKit 自己
會保持畫面並展示 waiting UI，不需要額外 overlay、snapshot 生命周期或解除
邏輯。

### 6.4 在 Server 做 latest-wins、coalescing 或節流

HLS Proxy Server 是透明的權威狀態／操作搬運層，不是互動優化器。它不應：

- 合併 seek；
- 丟棄中間操作；
- 猜測最新操作才有效；
- 為等待 Aether 建立長窗口；
- 根據 segment demand 自動創造 seek。

如需 UI 操作策略，應在操作入口明確處理；不能藏在 Server transport contract
內。Server 只允許維持完成同一 generation 所需的最小等待 gate。

### 6.5 從 `timeJumpedNotification` 推導使用者 seek

AVPlayer 自身 seek、clock correction 與 Proxy 同步都可能發出 time-jumped
通知。此通知不能可靠區分使用者意圖，會造成重複 seek 或回授循環。

### 6.6 透過 codec 解決 thumbnail

H.264 與 HEVC 都可能被 AVKit 產生 thumbnail。將 black-proxy 改為 HEVC 並未
消除 thumbnail，反而曾破壞 pause／seek 穩定性。

正確做法是保持已驗證的 Proxy 媒體 contract，並在 item ready 後關閉 video
item track：

```swift
for track in videoTracks {
    track.isEnabled = false
}
```

這會保留 duration、audio-capable transport 與 AVKit 控制器，同時移除可供
thumbnail 分析的 video track。

## 7. Native AVPlayer route 的隔離

`HybridPlaybackSession` 在兩個 route 都會成為 `AVPlayerViewController` 的
delegate，但快速通道只允許 `snapshot.route == .avKitProxy`：

- `.nativeAVPlayer` 直接使用 AetherEngine 發布的同一個 AVPlayer；
- `timeToSeekAfterUserNavigatedFrom` 在 native route 原樣返回 AVKit target；
- 不建立 Proxy generation；
- 不向 Aether 額外發送 Proxy seek；
- 不改變原生 AVPlayer 的 pause、rate 或 seek 行為。

Syncnext App 的視覺 seek automation 另受 `#if DEBUG`、
`SYNCNEXT_HYBRID_HISTORY_ACCEPTANCE=1`、
`SYNCNEXT_HYBRID_VISUAL_SEEK_ACCEPTANCE=1` 與 `.avKitProxy` route gate 限制，
不屬於正式播放路徑。

## 8. 可觀測性契約

調查 Proxy seek 時，至少同時記錄：

- operation origin；
- seek generation；
- old/target time；
- Proxy phase、time、rate；
- Aether phase、time、bufferedThrough；
- HLS request segment 與 resolved outcome；
- Aether seek dispatch／return；
- Server acknowledge 結果。

AVKit UI 快速通道的預期事件順序為：

```text
navigation-target-received
seek-prepared
avkit-seek-projected
navigation-forwarded-to-aether origin=avKit transport=seek-without-pause
navigation-seek-dispatched origin=avKit exact=false
seek-response acknowledged=true
renderer-landing-accepted origin=avKit
navigation-landed intent=position endDisposition=none
navigation-will-resume
avkit-resumed-landing
client-correction-began reason=avkit-landing
client-correction-completed reason=avkit-landing
```

`navigation-will-resume` 可能先於 Aether 回應。若落點與選點不同，兩者及
實際復播都須早於 `avkit-resumed-landing`。最後兩行只在需要校正載體時出現。

程式式 `.position` 須在同一代看見下列事件。比對 `requested`、`rendered`、
`server` 和 AVPlayer 完成時的 `proxyTime`，並分開檢查後續實際呈現時鐘。

```text
seek-prepared
server-seek-projected origin=programmatic
navigation-forwarded-to-aether origin=programmatic transport=seek-without-pause
seek-response acknowledged=true
renderer-landing-accepted eventID=… requested=7.4 rendered=8.0 server=8.0
seek-dispatched reason=renderer-landing target=8.0
navigation-landed intent=position
seek-completed finished=true target=8.0 proxyTime=8.0
```

裝置 console 與 AppLogger 可能令同一事件出現兩次；判斷操作數量時應以
generation，而不是原始行數計算。

以下訊號代表模型可能回歸：

- `origin=avKit` 同時出現 `server-seek-projected`；
- `transport=pause-then-seek`；
- Aether 已返回但 generation 沒有 acknowledge；
- AVKit 請求遠端 segment，但沒有新 generation；
- 舊 generation 的回應恢復了新 generation 後的播放。

## 9. 驗收方法

Proxy transport 不能只靠 unit test 或 AVPlayer callback 驗收。最低要求是：

1. 使用真正會選擇 `avKitProxy` 的長影片；
2. 從 HLS Proxy Server observation 判斷 target、generation 與 resolved
   segments；
3. 驗證啟動、Pause、恢復與 seek 後繼續前進；
4. 執行至少五次連續前後 seek；
5. 執行至少向前 15 分鐘與向後 10 分鐘的 seek；
6. 每次 seek 後截取 AVKit UI，核對時間軸位置與 waiting indicator；
7. 確認沒有 `pause-then-seek`，也沒有 AVKit seek 經 Server event 重複回送；
8. 執行 `swift test`、HybridSmokePlayer tvOS build 與 Syncnext 實體裝置 build。

連續後退回歸使用原生方向鍵。AV1 從 72 秒附近連退四次，VP9 從 120 秒附近
連退五次，MPEG-2 從 120 秒附近連退四次。先記錄最後一次後退恢復播放後的
偏差，再快進 10 秒作對照。另以五分鐘 VP9 從 180 秒附近連退十次，不再操作，
持續觀察至少 30 秒。以 AVPlayer 與同一播放軸上的畫面時鐘比對，穩定播放時
差距應在 0.3 秒內。分開記錄跳轉、等待及校正期間，確認未多送導航或中斷畫面。

App 的 Debug case `AVKitSeekResume` 以 `--avkit-seek-resume-url=<URL>` 掛載長片
Proxy fixture。等 `waiting-for-pause` 後按暫停，等 `waiting-for-navigation` 後用
方向鍵選定位置並按播放。每步核對單一 generation、AVKit 完成定位及兩個播放時鐘
皆前進。共五步，長距離前後跳轉由遙控器選定。

### 9.1 使用遙控器驗證吸附及復播

App 的 Debug case `AVKitSeekLanding` 掛載正式播放器，只觀察控制事件和時鐘。
使用已查驗關鍵幀從 0 秒起等距排列的測試片。下例適用於 150 秒、每兩秒
一個關鍵幀的 AV1 片源。

```text
--syncnext-acceptance-case=AVKitSeekLanding
--syncnext-acceptance-run-id=<UUID>
--avkit-landing-url=<URL>
--avkit-landing-gop=2
--avkit-landing-steps=2,-1,2,-2,1
```

1. 在 `waiting_for_pause` 按播放／暫停。兩端都暫停且 generation 未變才進入選點。
2. 在 `waiting_for_selection` 按方向鍵，正數向右、負數向左，絕對值為次數。
   再按播放／暫停確認。每步以一次原生導航提交，每按一次方向鍵約移動 10 秒。
3. 核對同代的選點、實際落點、復播與校正順序。AV1 要有至少一次明顯吸附。
   等距關鍵幀不適用的精確定位片源用 `--avkit-landing-gop=0`。長片可用
   `--avkit-landing-steps=93,-65` 核對長距離跳轉。
4. 另以 `--avkit-landing-steps=6 --avkit-landing-bursts=-4,1` 驗證播放中
   的連續方向鍵。在 `waiting_for_burst` 直接按鍵，每次輸入各產生一代。
5. 復播後取樣 8 秒，至少 24 筆穩定樣本且前進至少 7 秒。十次連按後改為
   30 秒、至少 90 筆並前進至少 29 秒。AVPlayer 和 Server 各自相對呈現
   時鐘的最大差距均須在 0.3 秒內，播放器、item、delegate、overlay 保持一致。

遙控器控制確認時機。單按方向鍵後要在選點仍顯示時確認，可於復播後再截圖。
在書房電視 tvOS 26.6.1 上觀察到，停留期間控制列可能收起。其後按播放
只恢復原位置的速率，沒有 `navigation-target-received`。這種操作沒有
提交導航，不能計為 seek 通過，也不能由 Proxy 猜測滑桿位置補送 seek。

### 9.2 程式式定位的獨立驗證

App 的 Debug case `ProxySeekLanding` 使用可見時間碼、已查驗關鍵幀位置的片源。
每一步填入操作、請求秒數、預期落點。以下例子適用於每兩秒一個關鍵幀、
7 秒落到 6 秒而 7.4 秒落到 8 秒的 AV1 測試片。

```text
--syncnext-acceptance-case=ProxySeekLanding
--syncnext-acceptance-run-id=<UUID>
--proxy-landing-url=<URL>
--proxy-landing-steps=playing:37:36,http:7.4:8,skip:7.4:7.4
```

- `paused` 及 `settledPause` 保持暫停 12 秒供截圖。後者先暫停 4 秒再定位。
  同代呈現時間、Server、AVPlayer 與預期落點的誤差均須小於 0.1 秒。
  截圖另比對畫面時間碼和以整秒顯示的 AVKit 進度，記錄滑桿是否持有焦點。
- `hold` 在確認暫停的三個時鐘後直接進入下一步。`remotePlay` 會先做程式式
  定位再等待按播放，可診斷外部定位與原生滑桿的交互。這兩種操作都不代表
  使用者移動原生滑桿的過程，不能用來驗收第 9.1 節。
- `position` 定位後即可送 Play。`playing` 在播放中定位。`http` 檢查 App
  的本機 `POST /api/playback/seek` 回應，原生及 Proxy 路由另跑 `HTTPPlayback`。`skip` 驗證
  自動跳段維持精確位置。
- 有復播的步驟取樣 8 秒，至少 24 筆穩定播放樣本，進度至少前進 7 秒。
  AVPlayer 與 Server 各自相對呈現時鐘的最大差距都須在 0.3 秒內。
- `--proxy-landing-rewinds=N` 在步驟後等待 N 次遙控器左鍵及一次右鍵。
  N 為 10 時省略右鍵，最後一段觀察 30 秒。每次輸入須恰好新增一代。

原有 `Aether770Integration` 按請求秒數判定定位精度。若 7 秒落到 6 秒，
仍會觸發其嚴格小於 1 秒的檢查。此結果須與三個時鐘能否對齊分開記錄。

驗收結果只適用於當時的 exact App／package／來源與裝置；歷史紀錄由 Git 查閱。
日誌與截圖可能包含本地裝置／路徑資訊，不應提交到公開 repository。

## 10. 修改前檢查表

修改 AVKit UI Proxy 前必須回答：

1. 這是 AVKit 操作、Server authority，還是 Aether material event？
2. 是否改變了 HLS Proxy 對 duration、rate、playhead 或 generation 的權威？
3. 是否錯誤地讓 Aether playing/paused/seeking 反向控制 Server？
4. 是否加入 Pause、Play、freeze、coalescing 或 fallback 來掩蓋事件延遲？
5. AVKit 是否仍能從真實 HLS 狀態推導 `waitingToPlay`？
6. 同一使用者 seek 是否只向 Aether 發送一次？
7. stale generation 是否可能恢復新操作後的播放？
8. native AVPlayer route 是否仍原樣通過？
9. 是否有實體裝置的連續、遠距離、前後 seek 與 UI 截圖證據？

若任何答案不明確，先增加 generation／phase／segment 日誌並重建完整事件時間
線，不應先加入新的 transport 狀態。

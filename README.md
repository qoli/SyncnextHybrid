# SyncnextHybrid

Syncnext 的本地 Swift package 播放整合邊界：App 只 link／import `SyncnextHybrid`；
AetherEngine 與 FFmpegBuild 是固定的官方 submodules。

## 準備

```sh
git clone --recurse-submodules https://github.com/qoli/SyncnextHybrid.git
cd SyncnextHybrid
./Scripts/apply-patches.sh
```

`apply-patches.sh` 會 reset／clean 兩個 submodule 再重播 Patch；先保存不屬於已審核
Patch 的工作。正式變更放在 root repo，不能只保留 dirty upstream source。

| 要查的事 | 唯一來源 |
| --- | --- |
| 正式版本、完整 SHA 與 remote | [Versions.env](Versions.env) 與 root gitlinks |
| 實際 Patch 與順序 | [AetherEngine series](Patches/AetherEngine/series)、[FFmpegBuild series](Patches/FFmpegBuild/series) |
| Patch bytes | [manifest.sha256](Patches/manifest.sha256) |
| 平台、products 與 dependencies | [Package.swift](Package.swift) |
| 上游更新與修改邊界 | [維護 SOP](Docs/HYBRID_MAINTENANCE_SOP.md) |

## 播放與分析

[HybridPlaybackSession](Sources/SyncnextHybrid/HybridPlaybackSession.swift) 對 App
提供 `AVPlayer`。native route 綁定 Aether 公開的 player；proxy route 由本地 HLS
提供 AVKit transport UI，真實影片呈現仍交給 Aether。
宿主以 `session.setExternalMetadata(_:)` 交付 AVKit 標題、封面等資訊；native
由 Aether 保存並在音軌切換等內部重建時套到新 item，proxy 套到 AVKit transport
item。`stop()` 清除這份 session 資料。宿主需另觀察 `AVPlayer.currentItem`，
讓 item 狀態與通知跟隨同一 player 內的替換。
原生純音訊綁定 Aether `audioNowPlayingSession.players` 中既有的 AVPlayer；
播放、暫停、seek、媒體時鐘與 stop 仍由同一 Aether session 擁有。播放器綁定
與前景恢復共用這個選取邊界。沒有 engine-owned AVPlayer 的純音訊解碼路徑
維持明確不支援，不另建播放器或重開來源。
`engine.load()` 失敗時 session 尚未交付給 App，Hybrid 先取消啟動觀察、呼叫
`engine.stop()` 釋放已協商的顯示條件與來源資源，再解除 surface 綁定並回報原錯誤。
僅 `unbind()` 不會重設 Aether 保留的顯示模式；清理返回時記錄同一 session 的
`SYNCNEXT_HYBRID_LOAD event=cleanup.completed`，不將它當作實測刷新率。
解碼後的內封／外掛字幕由
[HybridSubtitleOverlayView](Sources/SyncnextHybrid/HybridSubtitleOverlayView.swift)
依 source PTS 顯示，兩種 route 共用相同字幕層。Hybrid 在載入前宣告字幕最大偏移
為 0 秒，由 Aether 管理 bitmap 歷史及前向預取。
App 的插幀從 `nativeVideoPlayer` 讀取實際畫面的 AVPlayer；在代理控制路徑，
`mountNativeVideoOverlay(_:in:)` 將畫面掛載於 Aether surface 與 Hybrid 字幕之間。
原生遠端 HLS 的 VTT 由 AVPlayer 選取。掛載插幀畫面時，
`HybridNativeSubtitleOverlay` 以被動 legible output 將所選文字呈現在畫面上方；
不抑制原生字幕、不改選軌。item 替換會重新綁定，seek flush 清空舊文字，
`unmountNativeVideoOverlay()` 與 session detach 會移除鏡像。
字幕字形與描邊可用 [SubtitleStyleProbe](Examples/SubtitleStyleProbe/README.md)
直接比較固定 cue，不需經過訂閱、片源與播放流程。
外掛字幕推薦由 App 比對目前播放位置附近最多 20 個內嵌字幕起點，Hybrid 只轉送
已讀取的數值樣本、呈現獨立推薦組及套用手動選擇時的偏移。`0015` Patch 在
Aether 保留至少 180 秒的時間戳歷史，不為湊足樣本延長預讀，也不讀文字或做 OCR。
偏移隨準備完成的外掛字幕保存，重新選取只套用一次；不支援或證據不足時保留原狀態。
時間軸權責與手工驗收見 [AVKit proxy 模型](Docs/AVKIT_UI_PROXY_TIMELINE_MODEL.md)。

`HybridPlaybackSession.playbackClockDiagnosticFields()` 只讀取既有快照、engine／
source／AVPlayer 時鐘、generation、音軌、player／item identity 及 publisher
觀察時間，供 App 的既有進度、狀態與換址 checkpoint 寫入 HTTP log。
音軌選擇另以 Task-local session／origin operation 串起 SDK 已有的重建日誌；
`HybridAudioReloadDiagnostics` 只轉送已知事件與數值，其他 handler 仍沿用。
欄位不重新定義播放位置，也不改變 SDK 重建或時鐘觀察的生命週期。

有限 HLS 的既有 target-duration 修正由
[HybridHLSManifestFallback.swift](Sources/SyncnextHybrid/HybridHLSManifestFallback.swift)
擁有；只修正已 admitted 的直接 VOD media playlist，保留原始資源、headers 與
來源身份。錯誤、取消與 listener 清理由同一 session 處理。

立體聲環繞增強由 `HybridPlaybackRequest.stereoSurround` 與
`HybridPlaybackSession.setStereoSurround(_:)` 交給 Aether 的 AudioShaping。
Patch 0016 在軟解和音訊橋接的共同處理階段接受交錯 Float32 雙聲道，
依處理取樣率計算濾波與延遲，輸出 FL、FR、FC、LFE、左環繞、右環繞。
重設時清除濾波歷史。原有音訊時間軸、限幅器與輸出格式轉換繼續生效。
`stereoSurroundApplied` 表示選中音軌已套用處理，實際喇叭輸出另由宿主確認。
Patch 0017 讓已啟用升混的 HLS 點播在有限清單及 TS 節目表確認後，使用既有的
可跳轉 MPEG-TS 讀取器，影片保留自動解碼。一般 H.264 TS 未啟用時仍交給 AVPlayer。
播放中開啟時先探測分片，成功才在當前位置重建。關閉時回到原清單。HEVC TS
仍沿用原有的必要重封裝流程。直播、fMP4、分離音訊或字幕群組、加密首段及缺少
TS 證據的清單不進入此升混路徑。原生 HLS 未經 PCM 處理。
相關測試在 AetherEngine 的 `AudioShapingTests`、`Issue268HLSVODIngestTests`
與本套件的 `HybridRemoteSourceAdmissionTests`。

耳機空間音訊使用 `HybridPlaybackRequest.headphoneSpatialAudio`，預設關閉。
`setSurround(stereoSurround:headphoneSpatialAudio:)` 一次更新喇叭與耳機的選擇。
耳機優先，不需要六聲道輸出。Patch 0019 讓立體聲先升混至虛擬 5.1，再交給
`AUSpatialMixer` 產生雙耳訊號。已知多聲道使用原始聲道布局，不重複升混。
使用與立體聲環繞相同的有限 TS 接管條件，直播及未接管的 HLS 維持原生音訊。
`headphoneSpatialAudioApplied` 反映實際管線，與喇叭的 `stereoSurroundApplied`
分開。對已渲染的原生影片 item 暫停 AVPlayer 二次空間化，換 item 或關閉時
恢復先前設定。宿主使用單一「自動環繞音效」偏好，按輸出埠與最大聲道數選擇
升混、雙耳或原音。Hybrid 接受宿主的選擇，不負責推斷佩戴狀態或頭部追蹤。
聚焦驗證見 `BinauralShapingTests`、`HybridHeadphoneSpatialAudioTests` 及
[App 驗收規約](../Syncnext/Docs/SPEC/plugin_aether_integration_acceptance_runtime_v2.md#耳機空間音訊)。

Fingerprint V2 的 bounded PCM、明確 source／coverage 失敗下的既有 AAC extraction
與 matcher 入口，由 session 與
[RepeatedSegmentFingerprint.swift](Sources/SyncnextHybrid/RepeatedSegmentFingerprint.swift)
定義。分析失敗不改變播放 route 或音軌；失敗分類與 coverage 以當前測試為準。
PCM 取樣、AAC extraction 與指紋計算共用起點 0.05 秒／尾端 0.25 秒的 coverage
容差；尾端缺額只使用實際樣本，不補音訊，也不放寬中間連續性檢查。
`swift test --filter RepeatedSegmentFingerprintCoverageTests` 驗證此正式 PCM 邊界，
涵蓋 0.232104 秒尾端缺額、容差邊界及起點／內部中斷的拒絕。
matcher 從通過既有統計門檻的非重疊種子視窗估計線性時間漂移，
在原有指紋格點上重新對齊；固定偏移與漂移候選按完整區間的支持證據比較。
不補長、跨過真正的音訊中斷或設定固定片頭秒數。回傳值另保留整段相似度、
累積證據與 `alignmentTimeScale`，供 App 比較 N−1／N−2 參考及記錄判定。
`swift test --filter RepeatedSegmentFingerprintTests` 包含雙向時間漂移與中斷回歸；
設定 `FINGERPRINT_INTRO_FIXTURES` 為 App 凍結的 MDD 片頭目錄後，
`swift test --filter RepeatedSegmentIntroOfflineTests` 會經正式 HLS decoder、PCM 與 matcher
核對已人工確認的片頭音樂案例，輸出 `production-analysis.json`。
片頭／片尾 PCM、獨立解碼與 AAC extraction 的請求上限共用
`HybridFingerprintAudioRequest.maximumDurationSeconds`（300 秒）。
對已載入為 MP4、使用 loopback 播放的遠端來源（探測為非 HLS 或來源探測請求失敗），建立 0–300 秒的標準片頭指紋時改取快取的 2–300 秒。
分片可能缺少開頭音訊。指紋保留 2 秒來源起點，後續比對及跳過均使用原片時間；這也適用於和舊版完整指紋混用。
快取缺樣或中段不連續時直接回報失敗。直接要求 PCM 時依呼叫方指定的來源範圍取樣。

Session 的 `fingerprintAudioPlan(for:)` 依來源探測結果與已載入格式提供 provider 與取樣時機。
已載入為 MP4 且實際影片路徑為 software（包含 AV1）時，片尾預先選用同一來源及
所選音軌的 bounded independent demuxer，片頭完成後即可採集 300 秒片尾，不等待播放
進入片尾。軟解路徑沒有 loopback SegmentCache；這個選擇在取樣前決定，失敗時明確回報，
不再啟動 AAC extractor。loopback MP4 仍沿用原有 playback-cache 策略。
一般 HLS VOD 用獨立 bounded HLS reader，片頭完成後即可取得片尾；HEVC MPEG-TS HLS
保留片頭 cache／片尾獨立 reader。直播明確不支援固定片尾分析。
已確認的有限 EBML 來源使用主播放的 SegmentCache 取得片頭與片尾音訊。
快取片頭依分片順序轉換 PCM 並計算指紋。各段共用一個重取樣器，沿用同一個 hop 格點、
前兩幀的頻譜比較及未滿窗樣本。只有完整素材及原 session 通過驗證後才交付指紋。
來源探測回報 `request-failed` 時，指紋取樣亦採用相同的有限格式策略，
啟播日誌保留實際的探測結果。片尾等播放進入其來源時間範圍且 seek 完成後才開始 cache material demand。
片頭的後續 batch 同樣等已觸發的 seek 完成，避免前綴比對跳過改變正在取樣的時間軸。
等待時間不消耗素材取得的 deadline。這條路徑的 cache 失敗明確回報，
不觸發重新讀源的 AAC extractor。
progress 以 `waitingForPlayback` 區分等待素材，實際取樣時才進入 `preparing`／`decoding`；
App 等待時收起分析進度並保留片頭結果，取樣與比對完成後才標記完成。
Session stop、呼叫方取消與音軌變更會撤銷
分析；獨立 reader 的取消會關閉自己擁有的 HTTP producer。
音軌版本 `audioSelectionRevision` 以 Aether 首次發布的選中音軌為基準。
每次選中 ID 改變（含切入或離開 `nil`）時，Hybrid 同步遞增版本並取消舊指紋工作，
等引擎寫入新值後再刷新選單與快照。單獨更新音軌清單或重複發布同一 ID 不遞增版本。
`swift test --filter HybridAudioSelectionObservationTests` 涵蓋原生 HLS 先更新清單再發布選中音軌、
重複通知及快速來回切換。

獨立解碼器按每幀的取樣格式、取樣率與聲道配置選用重取樣器。配置變更時先處理同一時間軸
上的延遲樣本，再以新配置繼續產出 48 kHz mono PCM。缺少預期的音訊資料平面時回報解碼錯誤。
`swift test --filter HybridFFmpegAudioDecoderTests` 涵蓋 5.1 到雙聲道切換後的樣本與時間戳連續性。

DoH 等 process DNS policy 由 App 設定；播放 request 可明確指定
`heldSourceConnection: true`，將上游的持續 HTTP/1.1 選項傳入 Aether 7.45.0。
HLS VOD 的同源分片由官方 transport 持有連線，FIFO、framing、背壓與取消
仍由上游實作。DoH 不再要求另外一套全 HLS HTTP/1.1 relay，清單可以使用
HTTP/2；DNS provider 與 preferences 留在 App。原生分片沒有可用的 host DNS
metrics 時保持未確認，AVKit 與 Hybrid 字幕層維持原有呈現責任。

## Aether 可選組件

Hybrid 編入 `TrueHDObjectAudio`、`DTSXObjectAudio`、`DualLayerDolbyVision` 與
`DolbyVisionStillReshaping` 四個 package traits；`TrueHDReferenceRender` 是量測用
組件，不啟用。App 可透過 `HybridOptionalComponent.allCases` 的 `isBuiltIn`
查詢編譯能力，不需要直接 import AetherEngine。

音訊與 FEL 由每次播放明確選擇，既有呼叫預設為 `.off`／`false`：

```swift
let request = try HybridPlaybackRequest(
    url: url,
    objectAudioRendering: .apac(.l714),
    preferDualLayerDolbyVision: true
)
```

Syncnext 在「設定 → 播放器」提供空間音訊與 Dolby Vision FEL 兩個獨立開關，
皆預設關閉且下次播放生效。正式入口依設定分別選用 `.apac(.l714)`／`.off`
與 FEL `true`／`false`；Hybrid request 的預設值與獨立 probe 保持不變。

APAC 需要 OS 26 以上；喇叭配置必須對應接收器實際配置，音訊會經過有損重新編碼。
來源、解碼能力與有效路由仍由 Aether 決定；傳入選項不代表該來源已使用該能力。
`session.supportsCacheBackedStills` 與 `session.scrubThumbnail(atSeconds:)` 暴露
播放快取縮圖，包含 DV 靜態圖 reshaping；未支援或尚無素材時回傳 nil，查詢本身不讀源。
7.51.0 起上游可在來源閒置時，以同一 request budget 預取 keyframe still ladder；
此排程與連線上限由上游擁有。

這些選項不更換既有 fingerprint／音樂辨識 provider。正式 release 的 FEL 路徑
沒有 native SegmentCache，APAC 也不是 FFmpeg 音訊分析可解碼的格式，因此不能
把一般 HLS 的 PCM 驗收當作 FEL／APAC 的分析相容證據。HDMI 輸出與實際 FEL
畫面仍需書房電視驗收。7.50.0 的 `.render`／`.lpcm` 與 7.52.0 的 audio shaping
尚未暴露為 Hybrid 產品選項；現有 App 空間音訊開關仍明確選擇 `.apac(.l714)`。

## 來源地址更新的宿主邊界

`HybridMediaResponse` 將既有 privacy-safe media response 轉為型別化通知，
保留 source/resource SHA-256 與 HTTP status；不新增探測或變更 Aether 重試。
原插件、episode input、使用者恢復政策及 session 替換由 App 擁有。
`HybridPlaybackRequest.replacingSource` 保留原播放選項與外掛字幕，更新來源、
headers 及起始位置；`initialAudioTrackID` 經 Aether 公開 load 參數在首次載入指定
原音軌，實際選軌不符時明確失敗。沒有原 resolver 的來源不自行猜測新地址；
App 的恢復與書房驗收契約見 `Syncnext/Docs/Reference/app_logging.md`。

## 驗證

```sh
swift test
bash Scripts/test-playback-load-failure.sh
```

後者在無 VT／tvOS UI 的 fixture 中執行正式 load／error 邊界，核對來源失敗與取消
在回報前停止 engine、釋放 24 Hz 條件及啟動觀察，成功載入則保留播放狀態。
它不取代支援 VT 裝置上的 HDMI 刷新率驗收。

tvOS 播放與 UI 的獨立驗證工具是
[HybridSmokePlayer](Examples/HybridSmokePlayer/README.md)，具有明確選擇的
`aetherEngine` 與 `hybridAVKit` 模式。其直接 Aether link 僅供診斷。
package tests、Simulator 與「書房電視」實機驗收分別記錄；舊版本報告不作為目前
pin 的通過證據。

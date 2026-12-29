# SyncnextHybrid 維護 SOP

更新日期：2026-12-29
狀態：Active  
Owner：SyncnextHybrid

## 1. 目的

本 SOP 定義 SyncnextHybrid 的日常開發、AetherEngine 上游更新與 Patch
維護邊界。最高優先級是：

1. SyncnextHybrid 必須能安全吸收 AetherEngine 上游 release。
2. Hybrid 開發不得把產品需求轉嫁成 AetherEngine／FFmpegBuild 的長期
   維護負擔。
3. 所有上游例外修改都必須可見、可重播、可審核及可撤回。

### 1.1 現況權威順序

文件描述與 repository 現況不一致時，以可執行 contract 為權威：

1. `Versions.env` 與 root gitlinks 定義正式 AetherEngine／FFmpegBuild pins；
2. `Patches/<repo>/series` 定義實際套用的 Patch，`Patches/manifest.sha256`
   驗證其內容；
3. `Package.swift` 與 checked-in project configuration 定義支援平台下限；
4. production source 與 tests 定義現行 API、ownership 與失敗行為；
5. 舊驗收快照由 Git 歷史查閱，不得反向覆寫以上現況或代表目前 pin 已驗收。

目前正式 pins 與平台下限不在本 SOP 重複抄錄；應直接讀取上述檔案。第 2.2
節只為 active Patch identities 說明已批准責任，必須與 `series` 同步；
`series` 仍是 Patch 是否實際套用的唯一權威。

## 2. 不可違反的責任邊界

### 2.1 一般開發不得修改上游 owner code

任何一般功能、錯誤處理、UI、Syncnext-specific admission／AVKit presentation
route、recovery、日誌、automation 或其他產品行為，都必須實作在：

- `Sources/SyncnextHybrid/`；
- Syncnext App；
- SyncnextHybrid 自己的測試與文件。

不得直接在 `AetherEngine/` 或 `FFmpegBuild/` submodule 內完成需求，也不得：

- 在 submodule 建立產品分支或提交 patched commit；
- 把 patched commit 推到官方 repo、遠端 fork 或臨時 fork；
- 將沒有對應正式 `.patch` 的 dirty worktree 當作實作成果；
- 為了方便整合而更換 `.gitmodules` 的官方 remote；
- 把 Syncnext-specific admission、AVKit presentation、產品 recovery 或 log
  forwarding 放入上游 source；
- 使用模糊 fallback、另一個播放器或未記錄的替代路徑掩蓋 Patch／播放失敗。

AetherEngine 仍擁有 host options 之後基於 codec、carriage、能力與媒體正確性的
effective media-pipeline routing。Hybrid 不得複製該判斷；以上限制只禁止把
Syncnext-specific admission、AVKit presentation 或產品 recovery 下沉至上游。

點播由既有 URL 路徑交給 AetherEngine 取流，採用 App 透過
`HybridPlaybackRequest.preferredForwardBufferDuration` 指定的前向緩衝偏好
（預設 12 秒，0 代表自動）與漸進分片交付。使用者緩衝偏好只接受 0／4／12／30／45 秒五個選項，
由 `HybridVODBufferDuration` 與 request initializer 統一驗證。已保存的非法值
明確拒絕，不在播放時靜默改成其他秒數。偏好沿用既有 native loopback VOD 範圍，
並在 AVPlayerItem 替換後重新套用。Hybrid 的單路／雙路 Range 實驗 reader、專用 telemetry 與公開測試介面已
移除；較早的 Debug 緩衝四組實驗仍保留。來源供應商的分塊併發由貓源實作負責，
來源純讀與 upstream／記憶體觀測留在 App／SyncnextCatSource 的測試路徑。

`Scripts/apply-patches.sh` 套用後出現在 submodule 的 modified files 只是
可丟棄的本地建置狀態，不是可提交的上游開發工作。

### 2.2 現有 Patch 是凍結例外，不是擴張先例

目前已批准的 AetherEngine Patch 是：

1. `0001-local-ffmpegbuild.patch`
   - 將 AetherEngine 的 FFmpegBuild dependency 改為 sibling local path。
2. `0002-independent-audio-source.patch`
   - 暴露獨立音訊 reader 所需的最小 source、timeline 與 selected-track
     interface。
3. `0004-cache-backed-fingerprint-audio.patch`
   - 為 fingerprint v2 暴露最小、有限、可取消的 loopback VOD cache PCM
     batch；一次性 material demand 不改寫 AVPlayer consumer target。
   - 有限 PCM 窗口上限為 300 秒，與 Hybrid 的片頭／片尾請求一致。
     `CacheBackedFingerprintWindowTests` 直接呼叫 SDK 入口核對此上限；
     獨立解碼測試不取代 cache PCM 路徑的驗證。
   - seek 後 producer 可修正影片的 presentation seam；PCM 已按每段 audio shift
     還原來源時間並驗證完整覆蓋，不因影片映射的正常更新而丟棄。完成時仍核對
     load generation、session 身分及 source origin，真正換片或來源軸改變明確失敗。
   - 2026-11-22 批准擴充現有 Patch，加上可選、同步的逐段 PCM 回呼。reader 在同一
     worker 套用時間軸過濾後交付片段。Hybrid 持有重取樣器與指紋狀態，在整窗覆蓋及
     session 驗證通過後使用結果。上游提供同等的可取消逐段 PCM API 時可退役此回呼。
   - 2026-12-05 批准為 7.78.0 最小相容重整。保留上游分片 lineage 與 session parking，
     音訊 source shift 隨同一份 sealed bytes 保存、接管與清理，不改寫播放 consumer target。
   - 非 loopback route、音軌缺失、cache 不完整或 session 改變均明確失敗，
     不回退至獨立來源下載。
4. `0007-media-request-diagnostics.patch`
   - 依使用者本次要求，提供 opt-in 的實際媒體請求生命週期與 body 位元組摘要，
     讓停止播放後的晚到資料仍可追蹤；不記錄原始 URL、headers 或媒體內容。
   - App 日誌轉送與 session 停止事件留在 Hybrid；不改變 transport、route、
     取消、背壓、重試或既有 drain 行為。範圍與退出條件見第 8 節。
5. `0009-audio-tap-segment-pacing.patch`
   - 依使用者 2026-10-25 明確授權，修復長分片的正常預解碼被誤判為向後 seek，
     導致 tap 重複解碼、丟樣與辨識確認重置的缺陷。
   - 只以實際 playhead 倒退及既有 tolerance 判斷向後重新定位；完整分片超出
     preferred lead 時等待播放時鐘。保留前向 seek 重新定位及 discontinuity。
   - 同日再次獲明確授權，增加 `installAudioTap(lossless: Bool = false)`，僅音樂
     辨識啟用無損佇列；其他使用者維持預設 64-buffer 有損入口。不改版本、
     取樣來源或音樂辨識門檻。範圍與退出條件見第 8 節。
   - 2026-10-30 升級時移除已由上游取代的 pacing／held-buffer 實作，只保留
     opt-in `lossless`。預設使用上游 256-buffer 及 overflow discontinuity 契約，
     同時保留上游新增的 `channels` 參數。
6. `0011-progressive-http-disc-range.patch`
   - 依使用者 2026-11-09 明確授權，播放 demuxer 完成探測後，第一個順序補讀
     即可用長 Range。跳轉先以短 Range 建立落點，再接回長 Range。
   - 自 7.62.1 起重用上游 `ProgressiveRangeStream`，保留上述啟用與跳轉時機。
7. `0012-disc-open-diagnostics.patch`
   - 依 2026-11-24 發版前保存工作區變更的要求，將既有光碟開啟診斷納入可重播 Patch。
   - 僅以 `--aether-disc-open-trace` 明確啟用，記錄辨識階段、Range 位移、長度、
     嘗試次數、狀態、位元組及單調時間；不記錄 URL、headers 或媒體內容。
   - 不改變讀取、重試、逾時、路由或取消行為。完成該開啟延遲調查，或上游提供
     等效觀測入口後移除此診斷；不作為擴張一般日誌的先例。
8. `0013-software-video-frame-observer.patch`
   - 依使用者 2026-11-28 的 `Approved minimal Patch` 決定，新增可選的唯讀軟解
     像素畫格回呼，附 source-axis PTS 與 renderer flush generation。回呼位置沿用
     排序及 seek 過濾後的 renderer handover，不改解碼、音訊或 renderer 排程。
   - 回呼在 decode thread 執行，不持有 renderer lock；消費者不得阻塞或修改像素。
     Hybrid 負責畫格持有、時鐘讀取及過期資料釋放；VT、顯示與字幕疊層留在 App。
   - 每次升級須重驗排序、seek 世代、移除回呼與 load／stop 的重新掛接。上游提供
     等效唯讀畫格 API 後移除此 Patch；介面缺失時明確不可用，不擷取黑色 Proxy。
   - 2026-11-28 曾將 `Versions.env` 同步至既有 Aether gitlink `6128e35a` 以保留碼率
     API；自 7.78.0 起由 `0014` 保存該 API，pin 回到官方 release。
9. `0014-probe-bitrates.patch`
   - 依使用者 2026-12-05 明確批准，將既有 gitlink 中獨立的 `6128e35a` commit
     保存為可重播 Patch，讓 pin 回到官方 release，而不遺失原有碼率 Probe API。
   - 只提供 `SourceProbe.videoBitrate`／`containerBitrate` 及原有 FFmpeg 取值和測試；
     不新增讀源、封包計數、估算或 transport 行為。零值仍代表未知。
   - 上游正式 release 提供同等欄位與語意後退役此 Patch。
10. `0015-subtitle-timestamp-alignment.patch`
    - 依使用者批准的時間戳對齊設計及實作、保存要求，暴露已讀取的內嵌字幕起點，
      與準備完成之外掛文字字幕的局部時間偏移；比對、推薦與選取政策留在 App／Hybrid。
    - 時間戳獨立於封包與圖像儲存，至少保留播放位置之前 180 秒；最多取 20 個起點，
      歷史不足才從已讀取且連通的前方區域補足，不啟動或延長預讀。
    - 上游提供同等歷史樣本及可重選且只套用一次的外掛偏移 API 後退役此 Patch。
11. `0016-stereo-surround.patch`
    - 在既有 AudioShaping 處理立體聲 PCM 的 5.1 升混。App 掌握偏好和輸出能力；
      上游具備同等升混、重設及限幅能力後移除。
12. `0017-hls-vod-surround.patch`
    - 2026-12-13 開發者決定為 `Approved minimal Patch`。原生 HLS 不提供可處理的
      PCM，原本接管 H.264 TS 的公開選項會強制影片軟解，無法單獨處理音訊。
    - 僅為升混使用既有有限 MPEG-TS 讀取器和播放位置重建機制，保留自動影片解碼。
      不符合條件的清單維持原生播放，接管後重建失敗則明確報錯。
    - 升級需重驗啟播、暫停與續播位置、選軌、字幕保留、關閉及取消。
      上游能在不強制影片軟解下接管有限 TS 音訊並原位切換時退役。
13. `0019-headphone-surround.patch`
    - 依 2026-12-26 的耳機空間音訊需求，串接 `0016` 的立體聲升混與既有
      `BinauralRenderer`，讓 `0017` 切換有限 TS 時同步傳遞雙耳模式。
    - 原來的 `AudioShaping.clamped` 會排除這個組合，公開 audio tap 只能讀取，
      無法回寫播放中的 PCM。只開 binaural 會略過普通立體聲。另開播放器或獨立
      解碼時鐘會失去同一條限幅、換軌與跳轉管線，因此沿用原本的解碼及音訊橋接。
    - 耳機模式下六聲道只存在於渲染器前，輸出與路由協商均為兩聲道。多聲道
      走原生雙耳渲染，物件音訊維持按來源判斷。引擎提供實際雙耳處理狀態，
      Hybrid 管理 AVPlayerItem 的空間化，App 管理偏好與標籤。
    - 升級時重驗雙耳混音器可用性、布局切換、限幅與 PTS、seek 重設、物件音訊、
      TS 重建及軟解和橋接的處理狀態。未經渲染不得標成雙耳。上游支援立體聲
      升混後的雙耳輸出、有效狀態與同一 TS 切換時移除此 Patch。

`0018-profile7-base-pictures.patch` 自 7.87.0 起退役。無 RPU 來源的判定與
`baseLayerOnly` 選擇由上游 `DolbyVisionRecordAudit` 負責。升級時重驗
`DolbyVisionRecordWithoutRPUTests`、`DoviRpuGapFillerTests` 和書房電視
`RenrenMovie` 的首幀與時間軸，詳見第 8 節。

`0010-subtitle-bitmap-storage.patch` 自 7.62.1 起退役。Hybrid 使用上游 RGBA 儲存，
並在載入前設定 0 秒字幕偏移。見第 8 節及 [#929 真機驗證](https://github.com/superuser404notfound/AetherEngine/issues/929)。

`0005-query-wrapped-hls-segment-ingest.patch` 已由 AetherEngine 7.45.0 原生
`LoadOptions.heldSourceConnection` 的持續 HTTP/1.1 HLS transport 取代並退出。
`0006-hls-http1-networking.patch` 亦已退出；使用者接受上游 held-source 路徑，
將 DoH 責任收斂至 App 的 process privacy context，不再要求另外一套全 HLS
HTTP/1.1 transport。當時退出的觀測 Patch 不恢復；本次媒體取消觀測例外另見第 8 節。

FFmpegBuild 的 `series` 目前為空。這些例外只能維持已批准的責任，不得順便加入：

- 一般播放缺陷修復；
- 額外 route 或 recovery；
- Syncnext 片頭判定；
- AVKit proxy 行為；
- 超出 `0007` 位元組摘要及 `0012` 明確啟用的光碟開啟觀測範圍的一般日誌、telemetry 或 diagnostics forwarding；
- 與獨立音訊 reader 無關的 access-level 擴張。

原 `0003-hevc-mpegts-hls-vod-remux-workaround.patch` 已被上游正式能力取代並移除；
不得把它重新加入現行 `series`。退出紀錄見 Git 歷史。

`0008-http-disc-mime-recognition.patch` 已於 2026-11-05 退役。宣告光碟 MIME／prewarm
由 7.48.0 擁有，octet-stream ISO9660／UDF 辨識由 7.53.0 擁有；舊取消測試要求的
`sourceOpened` 時序不再作為維持生產 Patch 的理由。辨識及實際取消回歸保留在
root 擁有的 `Tests/UpstreamDiscRetirement/`，由隔離快照執行，詳見第 8 節。

## 3. 新需求的上游侵入 Gate

如果任何需求被判定為「只有修改 AetherEngine／FFmpegBuild 才能完成」，必須
立刻停止實作。可以進行 read-only 調查，但在與開發者完成深度討論並取得明確
決定前，不得修改 submodule source、Patch、`series` 或 manifest。

討論必須至少回答：

1. **需求與缺口**：Hybrid 現有 public API 缺少甚麼？
2. **邊界證據**：為何無法只在 SyncnextHybrid／Syncnext 實作？
3. **替代方案**：等待上游、調整 Hybrid 設計、降低功能範圍是否可行？
4. **侵入範圍**：預計修改哪個 repo、哪些檔案、API 與行為？
5. **長期成本**：每次上游 release 可能產生甚麼 conflict 或語意漂移？
6. **最小化與退出條件**：Patch 如何保持最小？上游何時可取代並移除它？
7. **失敗行為**：若不批准 Patch，功能應明確 unsupported、deferred 還是
   unavailable？

討論結果必須明確分類為：

- `Approved minimal Patch`
- `Hybrid-only redesign`
- `Upstream-first`
- `Deferred`
- `Rejected`

沒有明確結論即視為 `Rejected`；不得先改完再請開發者接受。

## 4. AetherEngine release 更新流程

### 4.1 確認更新候選

以官方
[AetherEngine Releases](https://github.com/superuser404notfound/AetherEngine/releases)
頁面作為更新指標：

1. 讀取最新 release 及 release notes。
2. 預設只選擇標示為 Latest 的正式 release；pre-release、draft 或只存在於
   default branch 的 commit 不會自動成為更新候選。
3. release 頁面只負責決定 tag；實際 pin 必須從官方 remote 將該 tag 解析為
   完整 40 字元 commit SHA。
4. 記錄 release URL、tag、完整 SHA 與檢查日期。

範例只表示解析方法，不代表批准更新：

```sh
git -C AetherEngine fetch origin --tags --prune
git -C AetherEngine rev-parse 'refs/tags/<release-tag>^{commit}'
```

不得以本地快取 tag、GitHub 顯示的短 SHA 或 `origin/main` HEAD 直接更新
`Versions.env`。

### 4.2 確認 FFmpegBuild 對應版本

先查看新 AetherEngine commit 的**未套 Patch** `Package.swift`：

- 若 AetherEngine 的 FFmpegBuild requirement 沒有改變，保留目前
  FFmpegBuild pin。
- 若 requirement 改變，從 FFmpegBuild 官方 remote 將對應 tag 解析為完整
  SHA，再更新 `FFMPEGBUILD_VERSION`／`FFMPEGBUILD_COMMIT`。
- 不得因為 FFmpegBuild 自己有更新就獨立追最新版；它必須服務所選
  AetherEngine release。
- 若 AetherEngine 的 requirement 無法唯一決定應使用的 FFmpegBuild
  commit，停止更新並與開發者討論。

### 4.3 準備 root repo 更新

更新工作只能由 SyncnextHybrid root repo 管理：

1. 確認 root repo 沒有未保存的其他工作。
2. 確認 submodule remote 仍是 `.gitmodules` 登記的官方 URL。
3. 確認目前 submodule dirty diff 完全來自現有 `series`；未知 diff 必須先
   處理，不能讓腳本清掉後假裝不存在。
4. 修改 `Versions.env` 的 release version 與完整 SHA。
5. 讓 submodule gitlink 指向同一個官方 commit；保持 detached HEAD。
6. 暫時不要修改 Patch。

`Scripts/apply-patches.sh` 會刻意 reset／clean 兩個 submodule。執行它代表
接受丟棄 submodule 內所有未保存檔案；root repo 與其他路徑不在此授權範圍。

### 4.4 驗證既有 Patch

在新 pin 上執行：

```sh
./Scripts/apply-patches.sh
```

成功的定義不只是 `git apply` 沒有報錯，還必須同時滿足：

- `0001` 仍只建立 sibling local FFmpegBuild dependency；
- dependency graph 沒有第二份 remote FFmpegBuild；
- `0002` 的 source、seekability、duration 與 selected audio identity
  語意仍正確；
- AetherEngine／FFmpegBuild HEAD 等於 `Versions.env` 的官方完整 SHA；
- Patch hash、`series` 與 manifest 一致；
- SyncnextHybrid Swift resolve、build、tests 與 generic tvOS build 通過；
- 從已 patched 狀態再執行一次腳本，仍得到相同 HEAD 與相同 diff；
- Syncnext App 仍只 link／import SyncnextHybrid，且 tvOS build 通過；
- 至少完成 native AVPlayer route、AVKit proxy route 與獨立音訊分析的
  bounded smoke validation。

Patch 能套用但責任範圍擴大、API 語意改變或功能已被上游取代，都不算通過。

## 5. Patch 失效時的處理

如果 `git apply --check`、build、tests 或語意驗證任一項失敗：

1. 立即停止 upstream update。
2. 保留上一個已驗證 pin；不得提交「先升級、稍後修 Patch」的中間狀態。
3. 不得使用 `git apply --3way`、忽略 whitespace/error、手動在 submodule
   解 conflict，或擴大 Patch 直到測試碰巧通過。
4. 不得將失敗改造成 fallback、跳過測試或降低既有 contract。
5. 建立 Patch 改進討論資料，至少包含：
   - 舊版與候選 release/tag/full SHA；
   - 失敗的 Patch 名稱與原始錯誤；
   - 對應 upstream 變更；
   - Patch 原始責任是否仍必要；
   - Hybrid-only、移除 Patch、等待 upstream 與最小重寫等選項；
   - 每個選項的上游吸收成本與驗證需求。
6. 與開發者完成第 3 節的深度討論。

只有在結果是 `Approved minimal Patch` 後，才可以建立獨立 Patch 改進任務。

## 6. 已批准的 Patch 改進任務

Patch 改進必須：

1. 從候選官方 commit 的乾淨狀態重新產生，不以舊 dirty diff 繼續堆疊。
2. 一個 Patch 只承擔一個已批准責任，並保留穩定套用順序。
3. 優先縮小或刪除 Patch；不得藉 rebase 增加未討論能力。
4. 正式修改只保存於 `Patches/<repo>/*.patch`。
5. 同步更新 `series` 與 `Patches/manifest.sha256`。
6. 重新執行第 4.4 節全部驗證。
7. 在 root repo 提交 release pin、gitlink、Patch 與驗證文件；不得在
   submodule 建立或推送 patched commit。

## 7. 提交前檢查

每個 upstream update commit 必須能回答：

- 選擇的是哪個 AetherEngine release、tag 與完整 SHA？
- FFmpegBuild pin 如何由該 Aether release 決定？
- 現有 Patch 是否原封不動通過？
- 若 Patch 有變更，對應的開發者決定在哪裡？
- `apply-patches.sh` 是否可重播兩次並得到相同結果？
- Hybrid tests、tvOS build 與 Syncnext smoke validation 結果是甚麼？
- submodule 是否維持官方 remote、detached HEAD 且沒有 patched commit？

root commit 只允許包含：

- `Versions.env`；
- AetherEngine／FFmpegBuild gitlink；
- 經批准的 Patch、`series` 與 manifest；
- 必要的 Hybrid compatibility change；
- 測試及驗證文件。

任何問題沒有證據即不得更新 pin。

## 8. 決策摘要

### 套用 AetherEngine 7.87.0（2026-12-29）

| 依賴 | 升級前 | 升級後 |
| --- | --- | --- |
| AetherEngine | 7.84.0 `da31ca6ab0286ae2363c6a53b728f7379e81bd76` | [7.87.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.87.0) `5e6a6ca964baa62ad8131952d6800f842d9d5b8d` |
| FFmpegBuild | 4.2.0 `1640e724dd7502ce0daf02fb57d1bf630a2f8055` | [4.4.0](https://github.com/superuser404notfound/FFmpegBuild/tree/4.4.0) `a3f67010553d887dbd92d27f928d03007f941391` |

本輪以官方 Latest 正式版 7.87.0 為準，其原始 `Package.swift` 要求 FFmpegBuild 4.4.x。
兩個 tag 均向官方 remote 核對完整 commit。保留 `0001` 後，依賴圖只含一份
本機 FFmpegBuild。Hybrid 與 SyncNext 的 SwiftPM 解析結果均為 LibDovi 2.3.0、
LibTrueHD 3.3.0、SMBClient 0.3.1。

**開發者決定**  `Approved minimal Patch`。舊 `0001` 仍匹配 4.2.0，
首輪回報 `error: patch failed: Package.swift:68`、`error: Package.swift: patch does not apply`。
開發者批准重整下列六項，驗證上游修復後退役 `0018`，並在調查文件測試後決定
先完成升級。保留既有播放行為，Seek 對齊另案研究。

- `0001` 只將相依改成本機路徑。`0002` 保留獨立讀取器介面，沿用新版 Demuxer 鎖定流程。
- `0004` 沿用上游 `takeLineage(from: muxer)`，保留指紋 PCM 所需的來源位移。
  `0007` 在關閉串流時保留診斷及上游共用資料的釋放流程。
- `0013` 保留軟解原始畫格、來源 PTS 與 flush generation。上游 video tap
  最寬 512 像素且只保留最新畫面，無法替代此介面。`0015` 更新字幕文件與測試上下文。
- `0009`、`0011`、`0012`、`0014`、`0016` 原樣重播。
  `0017`、`0019` 只增補文件，升混與耳機渲染程式碼不變。

**公開 API 文件**  官方 7.84.0 和 7.87.0 均通過公開成員檢查，兩版套用本機
功能後均缺相同的 10 個名稱。該檢查只在引擎 README 與 docs 搜尋名稱。
分別於 `0004`、`0013`、`0017`、`0019` 補上快取音訊、畫格觀測、
有限 HLS 升混和雙耳處理的用法、限制與回傳語意。四項文件測試通過，未放寬斷言。

**重播及測試**

- 升級前獨立重播 14 項與原本的子模組檔案樹相同。升級後執行兩次
  `Scripts/apply-patches.sh`，兩次均通過 manifest、13 項嚴格套用、SwiftPM
  解析、Hybrid 建置及測試、generic tvOS 建置。兩個子模組均保持 detached HEAD。
  兩次完整 tree 相同，AetherEngine 為 `c31b70aa1d6d4b29d8bb152df7e246695bbae739`，
  FFmpegBuild 為 `44597e2efd346cc0f799332b9b0c654e413de914`，後者無 Patch。
- Hybrid 兩次均執行 208 項，4 項外部素材測試跳過，零失敗。從 Explorer
  第 7、8 集本機素材各解出前 600 秒 WAV 後重跑全套，205 項通過，零失敗。
  尚缺第 20、21 集指紋封包與 MDD 片頭、片尾素材，三項跳過。載入失敗、
  取消與顯示條件釋放另由 `Scripts/test-playback-load-failure.sh` 通過。
- 由正式 tree 匯出引擎，啟用 Hybrid 相同的四個 traits，焦點 XCTest 53 項及
  Swift Testing 153 項通過。涵蓋快取、音訊 tap、分片、診斷、視訊觀測、
  字幕、升混、耳機雙耳渲染與 Dolby Vision 判定。
- SyncNext 正式目錄已驗證 OpenList。首次建置時 Xcode 未解析到 LibTrueHD 3.3.0。
  同步 App 的 `Package.resolved` 並依鎖定版本解析後，SyncNext 與內嵌 TopShelf
  均通過 generic tvOS 和 generic tvOS Simulator 建置。Simulator 僅驗證編譯。
  專案直接連結 SyncnextHybrid，App 原有直接匯入 AetherEngine 的程式碼仍在。

**書房電視**  tvOS 26.6.1、SyncNext 1.234 (628) 簽章 Debug。實機使用的
AetherEngine 候選 tree `2b7af1ce08e7e3322aafb50c36aa77b4ce1ef856`
與正式 tree 僅差 `docs/api.md`。驗收副本的 `RenrenMovie` 從裝置資料庫
取得唯一同名訂閱並按頁查找，未修改正式 App 的驗收程式。

- 上游 [#1310 修復](https://github.com/superuser404notfound/AetherEngine/commit/5bb130b5)
  涵蓋 Profile 7 與 8.1。無 RPU、保留 RPU、資料不足、TrueHD 交錯及排除
  雙層組裝的測試通過。未套 `0018` 時，老电影第 8 頁的《化石的荒野》(1982)
  在百度和夸克線路均以原生 AVPlayer 播放。兩線各六次取樣均為 3840×2160、
  ready、零掉幀，末次分別至 27.17 秒與 26.20 秒。截圖可見片頭。
  只驗證啟播及片頭，未驗證 HDR 輸出或整片。
- `Aether770Integration` 核對引擎版本為 7.87.0，原生 HLS 播放通過。
  AV1 代理播放通過 AVKit 導航與獨立音訊讀取，在 `2..<5` 秒取得 143999 幀，
  所選音軌不變。
- 另一次 AV1 程式式 `.position` 指向 7 秒，落點為引擎 6 秒、Proxy 7 秒，
  未通過小於 1 秒的斷言。AVKit 導航則兩者均為 7 秒。兩版的關鍵幀選擇
  演算法相同，未確認差距持續多久。保留原測試與
  [既有定位契約](AVKIT_UI_PROXY_TIMELINE_MODEL.md)，不把此項記為通過。

### #1310 原生播放首幀驗收（2026-12-18）

AetherEngine 7.84.0、FFmpegBuild 4.2.0，AppleTV6,2，tvOS 26.6.1。
沿用 7.78.0 的 30 秒 MKV 片段。封裝宣告 P7，但 722 幀中沒有 NAL 62 或 63。
原版 MinimalPlayer 走到 22.2 秒仍無首幀。只開啟 `baseLayerOnlyForProfile7`
即可顯示。只套 `0018`、使用預設選項亦能自動識別，16 秒可見字幕。
兩個有畫面的對照仍曾出現 AVFoundation -11868，狀態顯示 SDR，未驗證 HDR 輸出。

Syncnext 的 `RenrenMovie` 透過原生 AVPlayer 測得兩條網盤線路均恢復
3840×2160 畫面，兩輪各 6 次取樣均 ready。百度約 23 秒緩衝耗盡。
驗收只涵蓋啟播及片頭。引擎相關測試 79 項通過，Hybrid 204 項中 4 項
外部 fixture 跳過、零失敗。使用獨立 Git index 從 pin 重播兩次，與實作一致。

### 套用 AetherEngine 7.84.0（2026-12-18）

派工時 7.83.1，2026-12-18 複核 [Latest 正式版](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.84.0)
為 7.84.0（`da31ca6ab0286ae2363c6a53b728f7379e81bd76`）。依原始
Package.swift 的 4.2.x 要求選用 FFmpegBuild 4.2.0（FFmpeg 9.1，
`1640e724dd7502ce0daf02fb57d1bf630a2f8055`），LibTrueHD 解析為 3.2.1。
上游已含 #1262 的 AAC-LC／AC-3 靜音補幀（452474945），此邏輯由上游維護。
對照原有 12 個 Patch，沒有可完整退役的項目。

- 原樣重放 0011、0013、0014。載入後的 sourceVideoBitrate 無法取代
  SourceProbe 的 videoBitrate 與 containerBitrate，仍須驗證未知值為零。
- 0001 保持本機 FFmpegBuild。0002 保留獨立讀取介面。0004 沿用上游
  audioLeadIn，另記錄指紋分析所需的音訊時間軸位移。
- 0007 跟隨新的 TLS delegate 保留請求觀測。0009 保留各音訊後端的
  lossless 參數。0012 跟隨光碟目錄掃描、標題選取與 range 取消流程。
- 0015 保留字幕時間戳與外掛字幕偏移。0016 的軟解音軌資格判定移至
  SoftwareAudioProducerFactory。0017 保留上游重建期間的播放意圖與
  HLS 成長選項，升混仍只接受符合條件的點播來源。

驗證紀錄：

- 接續既有兩輪重播，兩次 Hybrid 各執行 204 項，4 項外部 fixture 測試跳過，
  零失敗。兩個 detached 子模組的現況與自官方 pin 重新套用 series 的 tree 一致。
  依賴圖使用本機 FFmpegBuild。Hybrid generic tvOS、SyncNext generic tvOS、
  generic tvOS Simulator 及書房電視簽章 Debug 建置通過。App 既有直接匯入
  AetherEngine 的程式碼仍在，本次沒有新增此依賴。
- Aether 焦點測試涵蓋音訊補幀、升混、快取、停播保留、音訊 tap、光碟 Range、
  請求診斷及字幕時間軸。追加一輪 XCTest 18 項及 Swift Testing 89 項通過。
- [#1262](https://github.com/superuser404notfound/AetherEngine/issues/1262#issuecomment-7706298957)
  使用原始合成片。放入 App 的 `Library/Caches/AE1262/`，用 Debug case
  `Aether1262` 分別帶 `--fixture=base` 與 `--fixture=adjusted`，直接播放另加
  `--direct`。loopback 存出的 `<runID>.mp4` 包含 init 及 79 個順序分片。
  書房電視 tvOS 26.6.1 兩檔皆經 nativeAVPlayer 以 1× 播過最後一組標記，
  adjusted 再 seek 至 290 秒並播放至 317.91 秒。直接 AVPlayer 兩檔均完成
  連播與 290 秒 seek 後重播。直接播放 adjusted 首輪遇到 App 狀態切換後
  逾時，從頭重跑通過。另以 AV1 測得 avKitProxy 在 122 秒 seek 前後時鐘
  前進，independentDemuxer 讀取所選音軌 2–5 秒取得 143,999 PCM frames。
- 兩檔各保留 8,000 個視訊及 15,000 個非負 PTS AAC 封包的內容與時間戳。
  base 未補幀，adjusted 補 27 幀（576 ms）。以 AVAssetReader 計算每組
  提示音相對首音的樣本距離，再對照閃光時間並扣除 base，片尾差異由
  588 ms 降至 12 ms，100 組最大差異 32 ms。原始 AAC 封包的 PTS 與
  累計樣本位置最大差異 20 ms。兩種量測不可混用。
- 保留限制：adjusted 有 21 個補幀在 fMP4 trun 的時長為零，與下一幀同 PTS。
  未套 Patch 的官方 7.84.0、套 Patch 的 macOS aetherctl 與書房電視
  組裝結果逐位元組相同。未改上游封裝。無 HDMI 同時鐘影音擷取，
  無法據此判定實體輸出同步，原始節目全片也未複驗。

### 套用 AetherEngine 7.78.0（2026-12-05）

決定：`Approved minimal Patch`。使用者先要求核對子模組本地修改，再批准重整
`0001`、`0004`、`0007`，完成 Hybrid／App 建置、測試與播放驗證後更新正式 pin。
App 建置發現既有碼率 API 未包含於官方 release 後，使用者另批准將其保存為
`0014-probe-bitrates.patch`，不刪除既有功能或更改碼率判定。

- 升版前以臨時 Git index 從 `6128e35aecaaf5131eb5ccf68af59c2871ddc64a`
  重放全部八份 Patch。28 個受影響的程式碼、manifest 與測試檔案完全吻合，包含
  未追蹤的新檔；唯一額外差異是 `Package.resolved` 移除本機 FFmpegBuild 的遠端 pin
  與更新 origin hash，其他依賴 pin 不變。未提交的程式碼無遺漏 Patch。
  此核對不等於 gitlink 已是官方 release：App 建置進一步確認 `6128e35a` 是以
  官方 7.70.0 為父節點的獨立碼率 Probe commit，不在官方 7.78.0 或目前 main
  的祖先上；保留其 API 需要另行保存為 Patch。
- 官方 Latest [7.78.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.78.0)
  解析為 `be269bb8ce92bd983bb9210636accbbc88060b70`；其未套 Patch manifest 要求
  FFmpegBuild 3.19.3，官方 tag 解析為 `719c466b737f227b491a3a2c63083dbac1969336`。
  不追隨 release 之後的 main commits。
- `0001` 仍只選用 sibling FFmpegBuild；`0004` 保留新 `lineage` 參數，並將既有
  audio source shift 隨 parking 分片交付及清理；`0007` 保留新的 request session
  選擇，僅重掛原有診斷。其餘五份 Patch bytes 與套用順序不變。
- 正式 checkout 的 `Scripts/apply-patches.sh` 完整連跑兩輪，resolve、build、Hybrid
  190 項測試（4 項缺少外部 fixture 跳過、0 失敗）及 generic tvOS 建置均通過。
  兩輪官方 HEAD、source tree 與 diff hash 一致，Aether tree 為
  `c886785791f109153f2e32d76ca6b5403b2a29ea`，與候選驗收版相同。兩個 submodule
  維持官方 remote 與 detached HEAD，沒有建立 patched commit；依賴圖只有一份 local FFmpegBuild。
- Aether 焦點測試共 89 項通過，涵蓋快取／parking／resident-run、音訊 tap、HTTP 光碟
  Range、媒體請求診斷、軟解畫格 observer 及碼率 Probe。新增 parking 回歸核對同一份
  分片 bytes 的 source shift 隨保留、接管、重寫及 recut 清理，不遺失或套用舊時間軸。
- Syncnext App 在候選及正式 checkout 均完成 Debug／arm64／generic tvOS Simulator 建置，
  無需修改 App 原始碼。既有 production／Debug 直接 `import AetherEngine` 未在本輪整理；本輪
  沒有新增直接 SDK 依賴，不能將建置成功記為已滿足「App 只 import Hybrid」的邊界要求。
- `SyncNext Data` tvOS 27.2 在最終九份 Patch 的同一 tree 通過原生 HLS 播放與
  `independentRemoteHLS` PCM（2–5 秒），以及 AV1 AVKit proxy 播放與
  `independentDemuxer` PCM（147–150 秒）。兩者各取得 143,999 frames、0 次中段
  不連續；122 秒跳轉誤差分別為 0 與 0.031 秒，跳轉前後均恢復媒體時鐘前進。
- H.264 MKV 的 native-route 斷言未通過；獨立 Aether baseline 確認該 Simulator
  實際選用 software 且沒有 AVPlayer，保留原失敗紀錄，未強制換路由重跑成通過。
  因而 cache PCM 播放路徑未驗收；近片尾 PCM 使用 harness 既有 `.front` request，
  不代表實際執行 `.back` resolver。片尾選擇策略另由 Hybrid tests 驗證。
  本輪沒有書房電視、HDMI／HDR／FEL／APAC 或原 ISO 長時間連播驗收；先前已知失敗不改記通過。
- 本輪可重播證據與日誌位於 `.build/Upstream778/`；升版前修改來源核對位於
  `.build/Upstream778Inspection/local-patch-audit.json`。最終 Simulator 證據位於
  `.build/Upstream778/smoke-final/acceptance.json`，原 MKV 失敗保留在 `smoke/acceptance.json`。

### 套用 AetherEngine 7.70.0（2026-11-19）

使用者閱讀下方候選驗收結果後，明確要求「套用給正式 hybrid」。依此決定，將同一份
AetherEngine 7.70.0／FFmpegBuild 3.15.0 pins 與已批准的六份 Patch 套用到目前正式
checkout，不等待原 ISO 連播與 seek 續播全數通過。這項採用決定不改寫驗收結果。

- 使用候選封存檔中的原 bytes，未另行重寫或擴大 Patch。官方完整 SHA 與候選紀錄相同；
  套用後 patched tree 為 `ce9be7952b22b98cf3c85beb7c2377b5fa09cab8`。
- 正式 checkout 的完整 `apply-patches.sh` 重跑兩輪，每輪 Hybrid 177 項（4 項外部
  fixture 跳過、0 失敗）及 generic tvOS 建置均通過；兩輪官方 HEAD、patched tree 與
  diff hash 相同。依賴圖仍只有一份 sibling local FFmpegBuild，六份 Patch 與 manifest 一致。
  本次正式套用的日誌與 tree 證據位於 `.build/Acceptance193/formal-apply/`。
- Syncnext App 的 Debug／arm64／generic tvOS Simulator 建置通過。Xcode MCP 確認專案與
  scheme 後，因現有 build 入口只提供具體 Simulator 選擇，此項使用 CLI 通用目的地建置。
  本次沿用同一 patched tree 的先前書房電視驗收證據，未重新部署或執行實機 case。
- 原 ISO 的 10 次 stall、25:00 落點續播失敗及下列未驗證項目繼續保留，
  [#1007](https://github.com/superuser404notfound/AetherEngine/issues/1007) 不改記通過。
- [5ML-193](https://linear.app/5mlstudio/issue/5ML-193) 同步記錄這次正式採用決定與整合結果；
  保持目前 main checkout。使用者之後另行授權僅將本次 Hybrid 升級獨立 commit 並 push，
  其他修改保留原樣；不包含發版。

### AetherEngine 7.70.0 候選驗收與最小相容重整（2026-11-19）

使用者已批准 `Approved minimal Patch` 並要求繼續驗收，追蹤於
[5ML-193](https://linear.app/5mlstudio/issue/5ML-193)。首輪結論為阻塞採用：原 ISO 連播及一項
seek 續播檢查未通過，且部分實機驗收仍缺證據，因此先恢復原正式 pins 與 Patch。
候選完整 Patch、pins、任務 case 與去識別化摘要保存為該 issue 的 Resources；
之後使用者明確決定套用，見上方正式採用紀錄。未通過與未驗證項目仍維持原結果。

- 官方 [7.70.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.70.0)
  固定於 `3cfe848106482150209281c176ed72df5ac2674c`；其原始 manifest 要求
  [FFmpegBuild 3.15.0](https://github.com/superuser404notfound/FFmpegBuild/releases/tag/3.15.0)，
  固定於 `d445e6daa180db73f12d47606a00c914f682e278`。
- `0001` 重生 dependency context；`0004` 保留上游新增的 cache store bookkeeping；
  `0007` 的 streaming observer 隨上游移至 `AVIOReader+ForwardOnly.swift`，並保留
  pool release 的 unread-byte refusal、1xx 與 redirect 修復。沒有新增 transport 或 recovery。
- `0011` 改用上游 `playbackStreaming`／`streams()`，保留探測後明確 admission 與原有
  seek 重設、取消契約；未 admission 的 discovery／獨立 reader 不得進入長 Range。
  新增實際請求回歸先證明縮減版誤進入 1 MiB Range，再恢復原 admission gate 並通過。
  上游自動啟用時機尚不能單獨取代此例外。
  `0002`／`0009` bytes 不變，FFmpegBuild 沒有 patch。
- 完整 `apply-patches.sh` 連跑兩次均通過，官方 HEAD 與 patched diff 一致；每輪 Hybrid
  為 177 項、4 個外部 fixture 跳過、0 失敗。安全、cache、取消與 ISO 聚焦測試為
  258 項 Swift Testing 加 27 項 XCTest，含憑證 origin／remote-HLS generation 及 admission 回歸；
  FFmpegBuild 47 項通過。最終 patched source tree 為
  `ce9be7952b22b98cf3c85beb7c2377b5fa09cab8`。
  generic tvOS、Syncnext 簽章 Debug 與 Xcode MCP tvOS Simulator 建置通過；Simulator
  執行行為尚未驗證。
- 書房電視 tvOS 26.6.1 使用任務 case `Aether770Integration`，同一份 4K HEVC fixture、
  六次 seek／preview 的程序取樣峰值由 388.42 MB 變為 229.51 MB；停止後四秒由
  197.95 MB 變為 183.54 MB。使用最終 tree 的結果，不採早期候選較低數字；兩版皆
  通過同組斷言。這是單輪受控比較，不能把差異
  全部歸因於 decoder budget，也不是上游 1.1 GB 案例的重現。
- 最終候選 11 組基本實機 case 通過：同源與跨來源認證 DASH、畸形 DASH 拒絕、
  coded 3840×2176／crop2160 HEVC、native／AVKit proxy 雙向定位、獨立音訊、cache
  fingerprint、受控 UDF ISO、4K 預覽，以及 HLS 起播與字幕 stand-in fetch 期間取消後換台。
  雙 origin 實際請求確認原站認證有效，異源保留普通 header 而無 Authorization／Cookie／Token。
  HLS 結果為生命週期與新 item 保留證據，沒有實際 HDMI 聲音確認；TLS trust suspension
  的實機情境亦未驗證。獨立 PGS UI 重播未執行，損壞媒體的解析邊界由聚焦測試覆蓋。
- 原 61.2 GB ISO 從 10:00 連播 210 秒，10 次 AVPlayer stall、15 筆 renderer 重新緩衝
  樣本、掉幀增量 0，未通過原門檻；八筆 8 MiB 與一筆 64 MiB Range 均為正確 206。
  run ID：`7C7A601C-C3A7-4B93-B04A-E359795853C0`。
- 同源五次 AVKit seek 均落點，四次通過續播；25:00 落點後 8 秒內 renderer 只前進
  4.76 秒、AVKit 前進 8.01 秒，該項未通過。
  run ID：`38A7B7A1-A59F-40A8-890A-59AA1D0CFA4C`。
  與較早版本的單輪網路條件不同，不能單憑此結果判定版本回歸；已知
  [#1007](https://github.com/superuser404notfound/AetherEngine/issues/1007) 不改記通過。
- 本機完整證據位於 `.build/Acceptance193/`，摘要逐項核對同輪唯一 terminal 與 JSON
  結果。CoreDevice 7000／中止的 host 檔案讀取、Home 前景啟動等待及 Companion 準備
  錯誤分開保留；最終 seek 補讀同一 PID／run，沒有重新播放或修改通過門檻。
- 恢復後重新跑完整 `apply-patches.sh`：177 項 Hybrid 測試（4 項跳過、0 失敗）及
  generic tvOS 建置通過；Syncnext 包含本次 Debug case 的 Xcode MCP Simulator 建置亦通過。
  兩個 submodule 為原官方 detached HEAD；原 Patch bytes、manifest
  與先前已驗證的 patched tree `4201757e99f326a5ebda4812dcae96035aae2f78` 一致。

### 套用 AetherEngine 7.62.1（2026-11-11）

- [AetherEngine 7.62.1](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.62.1) 固定於
  `d879ef83bc401decb5ac8e2b03b5c973c18db5d9`。上游要求
  [FFmpegBuild 3.14.0](https://github.com/superuser404notfound/FFmpegBuild/releases/tag/3.14.0)，固定於
  `2ff2238f6b65d7686e71c8aa9e45fa4e26f33e1d`。`0001` 仍只將依賴指向本機 sibling。
- `apply-patches.sh` 連跑兩次，兩次的官方 HEAD 與套用後的 source tree 相同，並與真機候選版一致。
  兩次 Hybrid 測試皆為 175 個案例、4 個跳過、0 個失敗；通用 tvOS 裝置建置及
  正式 checkout 的 Syncnext 通用 tvOS Simulator 建置通過。
- 退役 `0010`。正式播放在載入前將 `maximumSubtitleOffsetSeconds` 設為 `0`；引擎不會為字幕
  額外預取影片。書房電視 tvOS 26.6.1 的 HDR PQ 內嵌 PGS 及外掛 SUP 均通過。
  在同一段 10 分鐘 REMUX，從 PNG／60 秒改成上游 RGBA／0 秒，程序取樣峰值由
  436.52 MB 變為 429.15 MB，末 120 秒中位數由 395.81 MB 變為 348.56 MB。
  兩組回跳 120 秒後均重新顯示 PGS。這組比較同時改變儲存方式和保留範圍。
- 保留 `0011`，重用上游 `ProgressiveRangeStream`。書房電視的受控 ISO 通過，
  首次短讀後觀察到 64 MiB 長 Range；原生 AVPlayer 播放、跳轉、續播及獨立音軌讀取亦通過。
- 同一個 61.2 GB 原 ISO 從 10:00 起觀察 210 秒，原正式版 7.61.1 停頓 7 次，
  7.62.1 保留 `0011` 停頓 8 次，兩版連播皆未通過。候選版五個跳轉均落點，
  四個通過續播門檻。依使用者 2026-11-11 決定，本次更新不等原 ISO 通過；
  驗收條件保留，[#1007](https://github.com/superuser404notfound/AetherEngine/issues/1007) 繼續開啟。

### AetherEngine 7.61.1 候選版的最小相容重整（2026-11-09）

決定：`Approved minimal Patch`。使用者批准更新衝突的 Patch 並在書房電視驗證。

- 官方 [7.61.1](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.61.1)
  對應 `5f225054770230c4d6231b145b95352782170113`；其原始 manifest 要求
  [FFmpegBuild 3.13.0](https://github.com/superuser404notfound/FFmpegBuild/releases/tag/3.13.0)，
  對應 `9282e592b81d9aa1d699dcc70d46cf6b4d66b55f`。LibDovi 與 LibTrueHD 分別解析至
  2.2.0 與 3.2.0。Hybrid 仍編入原有四項可選元件；新的 `DolbyVisionFelCurves` 未啟用。
- `0001` 仍只指定本機 FFmpegBuild；`0010` 保留 PNG 儲存和上游 DVD／DVB 字幕畫布；
  `0011` 的一般及漸進式 Range 都使用上游 `URLRequest(engineURL:)`，保留停用內容嗅探。
  其他 Patch 的內容及套用順序不變。本輪未比較上游 RGBA 保留方案的十分鐘記憶體用量。
- 兩輪 `Scripts/apply-patches.sh` 的 SDK source tree 一致，依賴圖只有本機 FFmpegBuild。
  Hybrid 174 項測試中 170 項通過，4 項缺外部 fixtures 略過；Aether 焦點測試 112 項通過，
  包括字幕、Range／HTTP 拒絕回應和顯示切換。Hybrid generic tvOS、SyncNext generic tvOS
  Simulator 及 SyncNext 簽章 Debug 建置通過。
- 書房電視（tvOS 26.6.1，App 1.214 / 581）確認引擎為 7.61.1。`Aether761NativeAudio`
  的原生播放、30 秒定位、續播與獨立 demuxer 讀取選中音軌通過，取得 144,000 個 PCM frame。
  `Aether756Regression` 的 PGS 情境使用 AV1 軟解與 AVKit 代理，37 秒及 7.5 秒定位均
  準確，倒跳後字幕重新顯示，兩個時鐘在 10 秒觀察窗各前進約 10 秒。
- `RemoteISOBuffer` 重播同一份 61.2 GB《馬達加斯加》4K ISO、夸克原画線路，從原片
  10:00 觀察 210 秒，前向緩衝偏好 12 秒。八筆 8 MiB 與一筆 64 MiB Range 均回正確
  206。連播仍有 1 次 AVPlayer stall、3 筆 renderer 重新緩衝樣本，未通過門檻。
  與 7.56.0 同片段的前置緩衝中位數 4.95 秒／36 個掉幀相比，本輪為 2.21 秒／81 個掉幀。
  兩輪來源入流中位數分別為 88.8 與 85.6 Mb/s；單輪對照無法將差異歸因於引擎版本。
- 同源五次 AVKit 跳轉皆完成定位，續播檢查四次通過。25 分鐘落點本輪通過；10 分鐘落點
  之後 8 秒，renderer 前進 7.76 秒、AVKit 前進 6.88 秒，該項未通過。
  遠端 ISO 連播與跳轉均未通過完整門檻。當時保存候選 Patch 與報告，並恢復
  AetherEngine 7.56.0／FFmpegBuild 3.12.1。

### 套用 AetherEngine 7.61.1（2026-11-09）

使用者在 DVB 與 PGS 驗收後指定將上述候選版套用到 Hybrid。官方兩個 tag 的完整 SHA
與候選版一致，沿用實機驗收的 PNG 配置及 Patch 組合。

- DVB 原案在書房電視逐筆核對 CHI 字幕的結束時間與畫面，16 筆字幕均顯示。
  [#1001 實機結果](https://github.com/superuser404notfound/AetherEngine/issues/1001#issuecomment-6730455764)
- PGS 原案以兩組簽章 Release 在書房電視各播放同一份 57.8 GB REMUX 十分鐘。
  RGBA 組載入前將 `maximumSubtitleOffsetSeconds` 設為 0，PNG 組保留預設 60 秒。
  程序記憶體取樣峰值分別為 462.34 MB 與 431.25 MB，末 120 秒中位數分別為
  446.33 MB 與 403.93 MB。兩組回跳 120 秒到無保留 cue 的位置後都重新顯示 PGS。
  [#929 實機結果](https://github.com/superuser404notfound/AetherEngine/issues/929#issuecomment-6731082228)
- 遠端 ISO 的連播與跳轉門檻仍待通過。前一輪 7.56.0 與 7.61.1 各有未通過的項目，
  量測條件與結果見本節候選版紀錄。

### 0008 退役與取消契約重驗（2026-11-05）

決定：使用者明確要求「安排 0008 的退役」，採用上游原生實作並移除整份 Patch、
`series` entry 與 manifest entry。Aether 7.56.0／FFmpegBuild 3.12.1 pins、其他六份
Patch 的內容不變；不另建取消 Patch。

- 上游已在 [7.53.0 發布 #860 的 octet-stream 修復](https://github.com/superuser404notfound/AetherEngine/issues/860#issuecomment-6528673468)。
  7.56 初次整合時留下的六行處理，只為將 `sourceOpened` 提前到光碟交接之前。
  舊測試在此回呼取消，再要求 `isDiscSource == false` 及沒有先前的探測請求，
  實際上將內部進度回呼的位置當成取消契約；當時 `open` 拋錯的斷言仍通過。
- 回歸改為在原有上游回呼時序下確認取消確實發生、open 失敗且取消後沒有新請求；
  另在實際 HTTP response 到達時取消，覆蓋兩種 MIME 與 ordinary／held transports，
  要求不進入後續光碟探測且實際傳輸完成。AVIO 共用連線池可保留 idle keep-alive
  socket，不以整個 origin 的 socket 數歸零代替傳輸取消。
- 其餘 ISO9660／UDF、4 MiB title、prewarm、參數／大小寫、誤標、signature-only、
  一般媒體、suffix、seekable extraction 與 sequential-origin 回歸移到 root 測試目錄。
  原有測試 fixture helpers 只覆蓋到臨時 SDK 測試目錄，不進入生產 source 或 Patch。
- `Scripts/verify-disc-retirement.py` 從官方 pin 以臨時 index 重播剩餘 Patch 兩次，
  比對 tree，再執行辨識／取消及 Hybrid tests。使用 committed Hybrid source，避免
  混入其他任務的工作；不 reset／clean 現有 checkout。`--resume` 僅刷新同一來源
  快照並保留建置 cache。正式 SDK worktree 只反向移除已核對的 0008，並比對測試 tree。
- 上游 focused 測試 61 項及 Hybrid 167 項（4 項外部 fixture 略過）通過。依使用者
  指示，App 播放／seek／開啟中取消使用既有 `SyncNext Data` tvOS 27.0 Simulator；
  45 秒 ISO9660／UDF DVD fixtures 由 `Scripts/prepare-disc-retirement-fixtures.py`
  產生，來源無副檔名、MIME 為 octet-stream。兩種檔案系統的播放及 seek 均通過，
  UDF 補證畫面確認影片與控制列均持續前進；真實 GET 到達後取消在 0.028 秒返回，
  SDK 記錄 `errorCode=-999`、`afterCancelBytes=0`。此證據不代表原始遠端 ISO 或真機驗收。

### AetherEngine 7.56.0 的最小相容重整（2026-11-05）

決定：`Approved minimal Patch`。使用者已批准「最小 Patch 重整並繼續實測」，
並在確認連續 seek 是 Hybrid 既有問題後，要求登記已知問題並更新最新版。

- 2026-11-05 重新查核官方 Latest 為
  [7.56.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.56.0)，
  從官方 remote 解析為 `76ad51a7a0a13d4844c48a90db98d6ca6abcb458`；其未修改
  manifest 要求 FFmpegBuild 3.12.1，官方 tag 為
  `9c87af0231fd1403654c14a0e867fe8aa43c5bea`。
- `0001`、`0002`、`0004`、`0010` 只重定位既有責任，保留上游新增的 cache
  parked-store reset 與 DVB `reportedCanvas`。`0007`、`0009` 內容不變。
- 初次整合時，`0008` 移除已由上游提供的 ISO／UDF 判斷，因兩個舊取消 case
  保留六行交接檢查。其後核對發現失敗涉及進度回呼時序，已由本日退役決定及
  實際取消回歸取代；不再保留這六行。
- 自動跳片精度由 Hybrid 的 `.automaticSkip` 呼叫公開 `seek(to:exact: true)`
  保證；一般 `.position` 傳 `exact: false`，保留上游普通 seek 語意。兩者不增加
  上游 Patch，並共用原有 native／proxy transport 與片尾意圖處理。
- `apply-patches.sh` 只在 submodule 未初始化時執行 `submodule update`；已存在
  的 checkout 直接依 `Versions.env` 重設。這修復了更新尚未提交時，第二次重播
  先按 index 舊 gitlink 退版而撞上 patched worktree 的實際失敗。
- 重複 seek 命中 AVPlayer 載體快取的時鐘停滯已在 7.52／7.56 同源實機對照
  重現，登記為 [Hybrid #1](https://github.com/qoli/SyncnextHybrid/issues/1)。
  此次升級不修復該問題，也不把失敗驗收改記通過；成因與完成條件見
  [Proxy 模型第 5.1 節](AVKIT_UI_PROXY_TIMELINE_MODEL.md#51-已知問題重複-seek-命中載體快取)。
- 書房驗收使用 HDMI。AirPlay 依使用者指示保留待驗；引擎時鐘前進不代表實際
  聲音正常。隔離候選的 PGS、慢速來源及 native 音訊分析證據與正式 checkout
  更新後的測試／建置／實機結果分開保存於本機 artifacts。

### AetherEngine 7.52.0 的最小相容重整（2026-10-30）

決定：`Approved minimal Patch`。使用者在得知 7.47.0 至 7.52.0 的逐項
Patch 預檢衝突及保留責任後，明確回覆「批准最小 Patch 重整並繼續實測」。

- 候選為官方 Latest [7.52.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.52.0)，
  完整 SHA `db35d50e5c3d5b617551ca27ec7ef4a3d4e534e3`；依其原始 manifest
  配套 FFmpegBuild 3.11.0，SHA `ef0b7f0bd4620fb0dcd204c47db575da9a2236ab`。
- `0001`、`0002`、`0007` 只適配現有 dependency、獨立音訊介面與媒體請求
  觀測；不改 transport、route、取消或 recovery。上游新增的 diagnostics
  沒有 cancel-requested／取消後交付的位元組邊界，不能直接取代 `0007`。
- `0008` 移除已原生提供的 MIME／prewarm 實作，只保留從同一回應讀取
  octet-stream ISO/UDF volume descriptor 的既有責任及其回歸測試。
- `0009` 移除上游已提供的 pacing 修復，只保留音樂辨識 opt-in 無損交付；
  預設 overflow 行為與 dialogue channel 由上游擁有。
- `0004`、`0010` 保留既有責任。上游的 bitmap 歷史 byte budget 與 sidecar
  packet drain 不等同無損 PNG provider，不能僅憑記憶體改善宣告取代 `0010`。
  `0004` 的 collector 對上游新的 Bool 回呼明確回傳已接受，不改 PCM 內容。
- 不新增產品策略。Hybrid-only 實作無法更換 SDK 私有 reader／tap 佇列或
  bitmap provider；等待上游會阻擋本次新版實機驗證。每次升級仍需重播、
  focused 回歸、Hybrid／tvOS build 及書房電視的正式播放驗收。
- 書房回歸另重現原生純音訊 paused seek 的狀態誤報：AVPlayer 保持 rate 0，
  但 SDK 的 AVPlayer-backed audio 分支在落點發布 `.playing`（7.47.0 已有）。
  Hybrid 在既有 native navigation 保存實際的初始暫停意圖，透過既有
  `restoreRate(0)`／公開 `pause()` 同步落點狀態；不改上游或增加播放路徑。

### 盤迷 REMUX 的字幕圖像記憶體（2026-10-25）

決定：`Approved minimal Patch`。使用者在確認 public API 邊界、原型配置量、
維護與退出成本後明確回覆「批准最小 Patch 並驗證」。

- **需求與證據**：書房電視同一部 REMUX 的十分鐘觀察保留 2,185 張 PGS 圖像，
  展開 layout 約 289MB，其中約 258MB 的來源時間已過。Hybrid 可取得已解碼
  cue，但不能置換 SDK 持有的 provider；只改畫面不會釋放 SDK 的歷史像素。
- **替代與邊界**：等待上游會留下此配置；停用字幕、縮短歷史或刪除過去 cue
  會改變字幕、offset 或回退播放。最小修改留在既有 bitmap factory，使用
  ImageIO 無損編碼與 `kCGImageSourceShouldCache=false`，既有解碼 worker 執行，
  不另建 transport、播放路徑或 cache policy；官方 pin、remote 及 FFmpegBuild 不變。
- **範圍與正確性**：`EmbeddedSubtitleDecoder` 儲存已裁切的同一張圖，
  `SubtitleImage` 增加可選 backing byte count；既有 CGImage 使用者直接繪製。
  回歸比較透明度全範圍、隨機 palette 的實際 premultiplied RGBA、geometry、
  forced 標記、provider 生命週期及 PGS seek／clear／多物件生命週期。
- **成本與退出**：每次解碼增加 PNG 編碼，顯示時重新展開當前圖像；須以實機
  的字幕、播放進度及程序 footprint 驗證。升級需檢查 ImageIO metadata 與
  字幕回歸；上游提供等價緊湊儲存且同組測試通過後，移除 `0010`。
- **失敗與驗證**：編碼或 provider 建立失敗明確記錄並沿用既有 nil 圖像失敗
  介面，不靜默改用另一個儲存策略。配置 layout、encoded bytes 與程序
  footprint 分別記錄，不能把 encoded bytes 當成整個程序 RAM。

### 長分片音訊 tap pacing（2026-10-25）

使用者在《愛樂之城》開場曲漏識別後，明確選擇「允許最小 Patch，修復後實測」。
本次決策為 `Approved minimal Patch`，僅涵蓋 `0009-audio-tap-segment-pacing.patch`。
後續實測發現背景接收仍丟失 16 秒 PCM，使用者再次明確選擇「允許無損交付，
修復後再實測」，批准將可選無損入口納入同一 Patch。
上游已回報 [AetherEngine #864](https://github.com/superuser404notfound/AetherEngine/issues/864)，
包含固定 playhead 的最小重現、pacing 根因、可選無損交付需求及實機驗證結果。

- **證據與缺口**：書房電視播放 90 秒區間收到約 2,702 秒 PCM，來源時間反覆
  倒退，候選確認因 discontinuity／丟樣被重置。以原 `LoopbackAudioReader`
  與 15 秒分片重現：playhead 固定 95.1 秒，12 次 step 重複解碼 `[6,7]` 四輪。
  原 pacing 以 decoded end 超過 lead＋tolerance 推斷向後 seek；完整分片本身就
  可超過此差距，並未證明播放時鐘倒退。
- **邊界與替代方案**：public tap API 不暴露 pacing／分片游標控制。App 去重無法
  避免重複解碼及 lossy tap 已丟掉的音訊；更換輸入或 reader 會擴張產品路徑。
  等待上游則保留目前長分片識別不可靠的狀態。
- **範圍**：`AudioTapTypes` 的純 pacing 判斷、loopback 與 remote-HLS VOD reader
  各保存上一次 playhead，並補對應回歸。長分片超前只等待；playhead 真正倒退
  超過既有 tolerance 或解碼落後時重新定位。`AudioTapController` 與安裝入口
  增加預設 false 的 `lossless` 參數，true 時不淘汰排隊 PCM；Hybrid 只轉交此
  選項，App 音樂辨識啟用並依媒體時鐘直接讀取，不另建轉交 task／佇列。
  live reader 的取樣、PCM 格式、播放 transport、route、gate 與三次命中確認均不改。
  無損不修補來源本身的缺口，也不讓 producer 等待 consumer；呼叫方負責排空
  或取消串流。本地 loopback 的排隊量由 preferred lead 加完整分片決定。
- **成本與退出**：之後更新需重驗兩種 reader 的 step 語意及前後 seek。當官方
  release 原生區分完整分片 overshoot 與實際播放跳轉，並提供等價無損交付，
  且同組回歸通過，移除 `0009`，同步更新 `series`／manifest。不擴充為通用 reader 改寫。
- **失敗與驗證**：Patch 不匹配或測試失敗明確回報，不換源、不降低確認門檻。
  focused 入口為 `swift test --package-path AetherEngine --filter
  'AudioTap(Pacing|HLSReader|MonotonicGate|DeliverySource|Controller)|LoopbackAudioReader'`；
  burst 測試須確認延後消費的 200 筆全部保留，預設模式仍只保留最新 64 筆；
  Patch 重播、App 編譯及書房電視的正／負樣本各自驗證，任何一項不代替其他項。

### 無副檔名 HTTP ISO 辨識（2026-10-24）

決定：`Approved minimal Patch`。使用者在確認副檔名判斷缺口後要求先向 Aether
上游提交 issue，再編寫 Patch 修復。上游已建立
[AetherEngine #860](https://github.com/superuser404notfound/AetherEngine/issues/860)。

- 缺口：`Demuxer.openHTTP` 以副檔名作光碟路徑入口，忽略回應已宣告的
  `application/x-iso9660-image`。T4 opaque URL 因此把 ISO filesystem 直接交給
  libavformat，回報 `AVERROR_INVALIDDATA`。
- 邊界：HTTP transport、光碟 reader 與有效內容路由由 Aether 擁有。此修復留在
  該 owner，不在 Hybrid 複製 DiscReader，也不以改寫代理 URL 作產品依賴。
- 侵入：`0008` 只觸及 Aether 的 Demuxer、AVIO response metadata、prewarm
  metadata 與相應測試；不新增 public API，不變更官方 pin、remote 或 FFmpegBuild。
- 行為：以現有成功 HTTP 回應的 MIME 或相容 prewarm metadata 作探測線索，再由
  既有 ISO9660／UDF／DVD／BDMV 結構確認。2026-10-25 使用者在確認「無副檔名
  加通用 MIME」仍失敗後，明確要求修補及補上回歸，決定延伸同一最小 Patch。
  對 `application/octet-stream` 的 seekable VOD，從既有 AVIO 回應讀到 sector 16
  的 7-byte descriptor（`CD001`／`BEA01`／`NSR02`／`NSR03` 及 version），
  rewind 原 buffer 後才決定是否啟用 DiscReader；通用 MIME 本身不是光碟證據。
  live、forward-only 及宣告 sequential origin 不進入此探測。誤標 MIME 沿用既有 non-disc 行為，
  不新增 provider、重試或另一套播放路徑；光碟結構／Range 錯誤照常向上拋出。
- 替代方案：只保留副檔名會留下上游辨識缺陷；等待上游暫不修復當前失敗。
  使用者已選擇上游 issue 加最小本地 Patch。
- 成本與退出：之後每次更新需重新檢查 Demuxer open、response 與 prewarm metadata
  邊界。當正式 release 原生支援此辨識、且同組回歸通過時，移除 `0008` 並同步
  更新 `series`／manifest，不保留重複路由判斷。

退役後的 focused 回歸入口為 `python3 Scripts/verify-disc-retirement.py --output-dir <新的隔離目錄>`；
案例及 fixture helpers 由 `Tests/UpstreamDiscRetirement/` 擁有，不再依賴 Patch 注入。
使用本機 Range origin 與可開啟 MPEG-2 影片的 DVD
ISO fixture，覆蓋兩種 HTTP transport、MIME 大小寫／參數、prewarm、一般與誤標
媒體、既有副檔名、seekable extraction、取消交接及 sequential origin。通用 MIME
回歸使用 title 位於 4 MiB 的有效 DVD ISO，以及含 volume-recognition sequence
的 UDF Blu-ray 與有效 H.264 transport stream，必須辨識實際 title 及 video stream；
一般通用 MIME 媒體仍須正常開啟，且不得新增 HEAD／disc Range 探測。
原始遠端 ISO 與 tvOS 實際播放仍是獨立驗收，不以 fixture 開啟或編譯成功代替。

### 使用者要求的媒體取消觀測（2026-10-23）

使用者要求「先修復這三個已確認的問題，並補上底層媒體請求的日誌，方便確認
關閉播放器後是否還在下載影片」，並要求 `git commit` 保存本次結果。
本次決策為 `Approved minimal Patch`，僅涵蓋 `0007-media-request-diagnostics.patch`。

- **需求與邊界**：既有 public API 沒有引擎原始來源請求的 body 位元組與實際
  結束回呼；`stop()` 返回、App 封面請求或 loopback AVPlayer access log 均不能
  單獨證明上游來源已停止。系統網絡追蹤仍可另行驗證，等待上游 API 則無法提供
  本次要求的 App 日誌觀測。
- **範圍**：只在 AVIO 與 HLS ingest transport 的開始、回應、body 交付、取消及
  完成處插入可選 observer，新增 `MediaRequestDiagnostics` 與 focused tests。
  source／resource URL 只輸出 SHA-256；錯誤只輸出數字碼。Hybrid 擁有 sink
  安裝、App 轉送與 `MEDIA_SESSION` 停止事件，不將產品日誌 policy 下沉至上游。
- **成本與退出條件**：上游 transport 的 delegate、initializer 或 body completion
  語意變動時須重驗 hook；不接管 framing、排程、socket、背壓或 recovery。
  上游提供同等 per-request 位元組及實際完成觀測後，改用公開 API 並移除 `0007`。
- **失敗與限制**：未安裝 sink 時不建立 trace；Patch／API 不匹配明確失敗，不加
  替代 transport。AVPlayer 直接讀取遠端 HLS 不在此覆蓋；取消後單筆 body 回呼
  可能是在途資料，必須對齊 `sourceID`、時間與後續增量，不能把 stop 返回當成
  網絡完成。既有 `0001`／`0002`／`0004` 的責任及正式 pins 不變。
- **驗證**：以隔離 index 從官方 pin 重播兩次，比對完整 tree 與實作檔案，保留
  現有工作。focused transport cancellation／keep-alive／drain 測試、Hybrid
  tests、App lifecycle harness 與 generic tvOS Simulator build 分開驗證；
  這些結果不代表已完成書房電視的實機播放驗收。

### 已批准的遠端 ISO 漸進式 HTTP Range（2026-11-09）

本次使用者決定為 `Approved minimal Patch`，將連續 Range 交付留在
`0011-progressive-http-disc-range.patch`。Proxy 供片使用 Hybrid 的公開整合層。

書房電視重播同一份 61.2 GB《馬達加斯加》4K ISO 時，逐次讀取 8 MiB 的實測
約 60 Mb/s，同一媒體 URL 的 64 MiB Range 約 110 Mb/s。舊版播放期間的
來源入流約 67 Mb/s，開場瞬時媒體碼率曾超過 100 Mb/s。原先以整段回應完成
為交付條件，demuxer 的讀取等待持續造成代理畫面掉幀。

- 主播放 demuxer 完成光碟結構與串流探測後，連續補讀使用最多 64 MiB 的有限請求。
  跳轉後先讀一段小 Range 確認落點，下一次順序補讀即可接上長 Range。
  通過既有 HTTP 驗證及起始位元組檢查的資料立即交付，佇列達原有 8 MiB 上限
  即暫停 URLSession task，消費至一半以下再恢復。探測、warm、獨立 reader 和
  隨機定位沿用原本的請求方式。
- 短回應沿用既有有限重試，從第一個尚未交付的位元組續讀。非連續 seek、停止
  或關閉會取消舊請求並喚醒正在等待資料的 reader。
- 以固定版本隔離重播，覆蓋可早於回應尾端讀取、錯位和短回應、seek 及取消；
  裝置驗收以同一份 ISO 的前置緩衝、實際掉幀及前後跳轉為準。上游具備等效的
  漸進式光碟讀取與取消契約後，重跑同一組驗收再退出本 Patch。
- 書房電視 tvOS 26.6.1 使用 `RemoteISOBuffer` 重播 210 秒。前置緩衝中位數
  由 0 增至 4.95 秒，新增顯示層掉幀由 2,194 降至 36，最後約 137 秒無新增
  掉幀。開場 45 秒內仍有兩次 renderer 重新緩衝，AVPlayer 回報一次 stall。
- 同源五次 AVKit 前後定位均正確，四次通過落點後雙時鐘推進檢查。25 分鐘落點
  在 2.55 秒開始播放，接下來 8 秒新增 57 個顯示層掉幀，AVKit 前進 6.87 秒。
  開場與該落點的連播條件仍未通過。

### 已接受的原生 held-source 與 App DoH（2026-10-22）

使用者接受 AetherEngine 7.45.0 的原生 `heldSourceConnection` 播放路徑，並明確
要求保留 Hybrid 字幕能力、讓 DoH 由 App 正常啟用；若 `0006` 只剩觀測則退出。
這取代先前全 HLS 自訂 HTTP/1.1 networking 的要求。

- **責任邊界**：Hybrid 將 per-load `heldSourceConnection` 傳入上游 `LoadOptions`；
  持續連線、framing、FIFO admission、背壓、seek／cancel／drain 均由官方
  `PersistentHTTP1Transport` 與 `HLSVODIngestReader` 擁有，不以 Patch 重寫。
- **DoH**：供應商、設定 UI、UserDefaults 與
  `NWParameters.PrivacyContext.default.requireEncryptedNameResolution` 留在 App，
  在 process 初始化套用。所選 HTTPS resolver 是 Apple API 的 fallback resolver；
  系統既有加密 resolver／Private Relay 仍可優先使用，不能聲稱每次必定命中所選服務。
- **觀測**：只保留 App／Hybrid 自己 URLSession 的既有 metrics。上游 stream task
  的 DNS 協議未有直接證據時保持 unavailable，不為了補齊日誌而建立新 Patch 或
  更換實際承載媒體的 socket。清單可以使用 HTTP/2；HTTP 版本與 DNS 加密分開判讀。
- **字幕**：維持既有 overlay、source-clock cue 選取、掛載／移除與選單能力，
  不因網絡整合移除。字幕回歸測試與 tvOS build 需驗證。
- **驗收**：分開記錄編譯、測試、Simulator 與書房電視的實機證據。卡頓／恢復、
  無 key 請求、分片 DNS 與實際供應商未確認均獨立保留，使用者接受採用版本
  不等於將未覆蓋項目改記通過。

`0001`／`0002`／`0004` 只維持原已批准責任。Patch 重播可使用獨立
`GIT_INDEX_FILE` 從官方 pin 依序重播兩次，比對完整 tree 與 owning files，保留
現有 generated resolution 差異。這不等於執行過整支會 reset／clean 的
`apply-patches.sh`，也不取代其他尚未執行的整合驗收。

### 外掛字幕時間戳推薦（2026-12-07）

決定：`Approved minimal Patch`。使用者批准以目前播放位置為起點、優先過去
20 句、至少保留 3 分鐘時間戳的設計，要求開始實作，完成 Simulator 驗收後要求
`git commit` 保存。正式 Aether／FFmpegBuild pins 與既有 Patch bytes 不變。

- **需求與邊界**：既有公開字幕 cue 只代表當下呈現，無法在封包或圖像被淘汰後
  提供三分鐘歷史；PGS 起點也由 SDK 私有封包儲存擁有。只在 Hybrid 留存已顯示
  cue 不能補回尚未選取軌道的歷史；讀文字或 OCR 也無法提供跨語言的時間匹配。
- **最小侵入**：`0015` 增加數值 `SubtitleTimestampSample` 查詢、獨立歷史與來源
  時間原點；外掛文字準備可加入有限偏移，主／次字幕直接重選沿用同一偏移一次。
  PGS 只辨識帶可見物件的 PCS 起點，排除清除與像素事件。不新增 reader、解碼器、
  選軌或預讀策略。匹配、下載、推薦組、取消與手動選取由 App／Hybrid 擁有。
- **替代與失敗**：單靠當下 cue 或影片開頭的樣本不能滿足歷史與不同剪接版本需求。
  無支援軌道、未知幀率、seek 空洞、證據不足或多解均保留明確狀態，不自動選字幕。
- **維護與退出**：每次上游升級須重驗封包淘汰、PGS 起點、讀取覆蓋、disc 時間原點
  及外掛主／次重選。上游提供同等數值歷史與可保留的局部偏移後，移除 `0015`，
  Hybrid 改接官方 API；不得擴張為內容分析、產品匹配或另開讀源的介面。
- **已執行驗收**：App 字幕匹配回歸、SDK 歷史／封包／外掛字幕測試及 tvOS
  Simulator 編譯。`SyncNext Data` 原生播放器顯示獨立推薦組、20/20 與 −2.5 秒，
  手動選取後顯示字幕；樣本查詢前後媒體請求保持 3 次。書房電視尚未驗收。
  保存前再跑 App 字幕回歸、SDK 聚焦 26 項及 Hybrid 190 項（4 項跳過），均通過；
  官方 pin 的完整 Patch series 以隔離 index 重播兩次，tree 一致並與目前 SDK 檔案相符。

### 已授權的有限 VOD 清單 fallback（2026-10-03）

使用者已明確授權在 Hybrid source preparation 修正過小的
`EXT-X-TARGETDURATION`。僅直接 media playlist、`ENDLIST`、既有 admission
確認有限 native HLS VOD 時觸發：若最長 `EXTINF` 四捨五入後超過宣告值，
將宣告值提高至最長分片時長的 ceiling。此修正不硬編碼站點或數值。

Hybrid session 擁有僅綁定 loopback 的清單 listener；保留原分片時長、順序、
tags、headers，並以有效 response URL 將相對資源引用轉為絕對 URL。分片仍由
原站下載。診斷必須包含觸發原因、原／新 target duration、原／實際 source ID。
清單準備失敗不回退至原始不合法清單；初始化失敗、取消、stop、owner release
均釋放 listener。Live/DVR、master 的 ABR／音訊／字幕關係、HEVC remux 及既有
加密 admission 不擴張；獨立音訊分析仍讀原 request。

驗收使用原始 URL、原 headers、fresh HybridSmokePlayer `hybridAVKit` run，
要求 `nativeAVPlayer`、startup progress、seek landing、post-seek progress
及 terminal PASS，再於唯一授權的「書房電視」複驗。Direct `aetherEngine` baseline
不套用此 Hybrid-owned fallback，應獨立記錄其真實結果。

```text
一般 Hybrid 需求
  └─ 能在 Hybrid／Syncnext 完成 → 正常開發
  └─ 需要修改 upstream owner code → 停止並深度討論

AetherEngine 新 release
  └─ 現有 Patch 完整通過 → 驗證 Hybrid／Syncnext 後更新 pin
  └─ Patch 失效或語意漂移 → 保留舊 pin 並深度討論
                                  └─ 明確批准後才建立 Patch 改進任務
```

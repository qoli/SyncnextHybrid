# SyncnextHybrid 維護 SOP

更新日期：2026-10-16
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
5. dated validation reports 與 workaround 文件只記錄當時證據及歷史決策，
   不得反向覆寫以上現況。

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
   - 非 loopback route、音軌缺失、cache 不完整或 session 改變均明確失敗，
     不回退至獨立來源下載。
4. `0005-query-wrapped-hls-segment-ingest.patch`
   - 對明確 `.m3u8`／`.m3u` 的有限 VOD 先做 bounded playlist 與首段 PMT
     admission；只有 outer segment URL 無 MPEG-TS 副檔名、query 內包裹實際
     MPEG-TS URL，且 carriage 明確為 HEVC-in-MPEG-TS 時，才進入上游既有的
     seekable VOD ingest。
   - 上述窄路由把整個同源 segment sequence 放在單一、可取消的 HTTP/1.1
     keep-alive 連線上；請求不帶 `Range`，response body 以 bounded chunk 增量交付，
     每段仍受既有 byte ceiling 約束。下一段只有在前一段 framing 完整結束後才寫入
     同一 socket，因此這不是把併發上限改成 1，也不會為每段重新建連線。
   - transport 由 reader lifetime 持有；libavformat opening 若 supersede producer，舊代
     只排空當前 response 至 framing boundary、停止交付其資料，新代再沿用同一 socket。
     真正 reader close／cancel 才立即關閉連線，並保持可取消。
   - origin refusal、body framing 錯誤或超過 byte ceiling 均明確終止；不得改用 HTTP/2、
     另開連線重試、解析 query 內層 URL，或退回另一播放器 route。跨 origin redirect
     仍沿用既有 header replay policy，並因 origin 已改變而建立目標連線。
     普通 VOD ingest 完全保留既有 Foundation session、45 秒 resource timeout 與
     adaptive prefetch。
   - 不關閉 FFmpeg `extension_picky`／`allowed_segment_extensions`，不處理 live、
     fMP4、H.264、加密、不可達或 carriage 不明來源，也不新增播放器 fallback。
   - 上游須同時覆蓋必要 admission 與持續下載／seek 連線生命週期，且在
     AE#732 修復後通過實際播放驗收，才可再次退役。協議選擇與短 smoke 通過
     不足以證明慢速大分片及 seek 後續播正常；本次只恢復原樣 Patch，不擴張責任。

FFmpegBuild 的 `series` 目前為空。這些例外只能維持已批准的責任，不得順便加入：

- 一般播放缺陷修復；
- 額外 route 或 recovery；
- Syncnext 片頭判定；
- AVKit proxy 行為；
- 日誌、telemetry 或 diagnostics forwarding；
- 與獨立音訊 reader 無關的 access-level 擴張。

原 `0003-hevc-mpegts-hls-vod-remux-workaround.patch` 已於 AetherEngine 6.4.2
由上游正式能力取代並移除；[歷史退出證據](Workarounds/AETHERENGINE_HEVC_HLS_BLACK_WORKAROUND.md)
仍保留於 repository，不得把它重新加入現行 `series`。

`0005` 曾隨 7.36.0 升級候選嘗試退役，但後續持續播放驗收失敗；2026-10-16
依使用者最新指示恢復 7.33.2 與原樣 0005，等待 AE#732 修復後再驗收升級。
較早的 AE#733 admission 與 AE#732 HTTP/1.1／連線重用 bounded smoke 結果
仍是歷史證據，不能視為整段交付、deadline 與 seek 取消行為已完全取代 0005。
詳見 [7.36.0 ONE 驗收及回退報告](Reports/AETHERENGINE_7.36.0_ONE_VALIDATION_2026-10-15.md)。
原先把失敗歸因於 FFmpeg segment extension gate 的解釋仍已撤回；恢復的是
既有凍結 Patch，而非重新採用該因果解釋。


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

### 回退 7.33.2＋原樣 0005；等待 AE#732（2026-10-16）

依使用者明確指示，現行 checkout 恢復 AetherEngine 7.33.2／FFmpegBuild 3.7.0，
series 恢復 0001／0002／0004／0005；0001 使用原版上下文，0005 內容保持原樣。
固定 `heldSourceConnection = true`、優先綁定 native AVPlayer 及 smoke 後續觀察
均予保留，與已測過的隔離 0005 reference 相同。沒有建立或切換 root branch。

既有隔離 checkout、簽名比較 builds 與全部三輪證據保留不動。回退前另保存
7.36.0 candidate 的 root/index/worktree diffs、已修改及新增檔案、submodule pins
和完整來源檔案，以便重建候選。上游修好 AE#732 並有適用候選後，才重新驗收
啟播、seek、至少 120 秒續播、實際畫面及 PCM；不得只根據 HTTP/1.1 日誌
或較早的短 PASS 退役 0005。此為 deferred upgrade，沒有發布或自動升級。

### 7.36.0 升級候選與固定播放 transport 的驗收經過（已回退）

狀態：升級候選未通過持續播放驗收，已依上述決策回退。後續 ONE native run 在短 smoke 通過後，HTTP/1.1
ingest timeout，實際畫面停於約 19 秒並轉為 failed；不能以早先的 PASS
宣告 promotion 完成。依使用者指示保留現場，另建隔離 7.33.2＋原樣 0005
作為參考基線。三部不同影片的配對對比已完成：第一部 7.36.0 較順、第二部
兩版未就緒、第三部 7.36.0 HTTP/1.1 timeout 而 0005 持續播放。實際流量均為
DIRECT，但部分配對的遠端 IP 不同；不能將結果直接歸因於單一 Patch 或
IPv4／IPv6。完整量測、失敗嘗試及限制見當日驗收報告，promotion 仍未通過。
依使用者要求，已將三輪數據、整段交付／45 秒 deadline 的影響，以及
0005 串流交付與 seek 排空保留連線的參考建議回報上游，並重新開啟
[AE#732](https://github.com/superuser404notfound/AetherEngine/issues/732#issuecomment-6214652051)。

使用者明確批准升級、退役 0005，並批准僅更新 0001 的 `Package.swift`
上下文以配合 FFmpegBuild 3.7.1；0001 仍只負責 sibling local dependency，
0002／0004 原樣保留。舊 submodule 內未固化於 series 的 HLS 診斷差異
已保存 binary diff 與完整修改檔案，再由官方 pin 重建。沒有新增 patched commit。

Hybrid 在 `HybridPlaybackPlan.make` 固定設定
`LoadOptions.heldSourceConnection = true`，source preparation 保留同一份 options，
foreground reload 使用 Aether 已保存的 options。診斷應呈現 requested flag；
實際協議與連線重用由 upstream reader／AE#732 connection 日誌證明。
在 7.36.0 候選中，這個選項涵蓋 playback reader 與有限 HEVC MPEG-TS HLS ingest；
回退後 7.33.2 的窄 HLS 路徑由 0005 擁有 transport。
原生 AVPlayer remote HLS、前置 admission、字幕與獨立音訊分析維持各自的
network owner；不能由此推論 Hybrid 所有 HTTP traffic 都使用 HTTP/1.1。

本次亦移除舊 HEVC workaround 留下的 `forceAVKitProxy`。來源 admission 仍
選擇 Aether 的 TS → fMP4 ingest，但 presentation 一律優先使用 upstream
發布的 `currentAVPlayer`；沒有原生 player 才建立 AVKit UI Proxy。
初始化及 player 重新發布均採用同一個判斷；實際分流由 route diagnostics
與書房電視的原 ONE 影片驗收記錄確認。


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

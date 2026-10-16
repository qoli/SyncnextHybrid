# AetherEngine 7.36.0 ONE validation

Initial validation: 2026-10-15 (Asia/Shanghai)
Latest source and physical-device checks: 2026-10-16

**Current checkout disposition (2026-10-16): returned to AetherEngine 7.33.2 +
unchanged 0005 / FFmpegBuild 3.7.0 at the user's explicit request.** The
7.36.0 upgrade is deferred until the AE#732 implementation issue is fixed.
The existing isolated checkout, signed comparison apps and all test evidence
are retained, together with a complete pre-rollback 7.36.0 candidate snapshot.
The dated 7.36.0 results below describe that candidate, not the active pins.
Rollback replay/build verification is recorded at the end of this report.

Status: **AE#733 physical-device smoke PASS on the original ONE reproduction**,
using 7.36.0 without patch `0005`. Startup, the 10 s seek, strict post-seek
progress and actual video presentation passed on 書房電視. An earlier run
failed with an ingest transport timeout; the same signed binary later passed.
The exact cause of that transient timeout remains unresolved. **AE#732 also
passed** with its explicit HTTP/1.1 policy, recorded separately below. The user
subsequently authorized the formal Hybrid upgrade and patch retirement; its
integration status is recorded below. The October 15 HTTP 403 results are
historical evidence.

**Latest integration status: not accepted yet.** The formal 7.36.0 Hybrid
native run passed the short startup/seek/PCM assertions, then timed out in
the upstream HTTP/1.1 ingest and stopped at about 19 seconds. Four physical
screenshots confirm no continued video progress and a late `failed` state.
The isolated 7.33.2 + unchanged patch 0005 reference is built, and three
different-title paired rounds are now complete. Results are mixed: 7.36.0
played the first title better, both versions failed readiness on the second,
and 7.36.0 timed out while 0005 continued on the third. Different origin peers
and live-source variation prevent attributing those outcomes solely to 0005.
The dependency promotion therefore remains unaccepted. At the user's explicit
request, AE#732 was subsequently reopened for the transport implementation
follow-up, with all three paired rounds and recommendations published below.

## Upstream acceptance reports and closure: 2026-10-16

At the user's explicit request, the acceptance results were posted and both
issues were closed as **completed**. The published comment bodies were read
back and matched to the reviewed reports; fresh GitHub API reads confirmed
`state: closed` and `state_reason: completed` for each issue.

- [AE#733 acceptance comment](https://github.com/superuser404notfound/AetherEngine/issues/733#issuecomment-6207316510)
- [AE#732 acceptance comment](https://github.com/superuser404notfound/AetherEngine/issues/732#issuecomment-6207327951)

The comments disclose patches 0002/0004, the absence of 0005, the separate
transport settings, measured seek/progress results and acceptance limits.
They contain no signed playback URL, header value or local filesystem path.
Publication receipts and verified issue states are saved under
`.build/ae733-validation-20261015/issue-publication-20261016/`.

### AE#732 reopened for implementation follow-up: 2026-10-16

The user explicitly requested reporting the three-title comparison and
reopening AE#732 as a serious sustained-playback issue. The
[follow-up report](https://github.com/superuser404notfound/AetherEngine/issues/732#issuecomment-6214652051)
was published, then the issue was reopened. Fresh GitHub API reads confirmed
`state: open`, `state_reason: reopened`, and an exact match between the
published comment and the reviewed local body.

The report distinguishes the earlier bounded protocol/reuse acceptance from
the later readiness and sustained-playback failures. It includes all three
paired results, including the first pair favoring 7.36.0, the HTTP/1.1 timeout
lines, official exact-commit source links, whole-segment delivery, the 45 s
exchange ceiling, and the concrete 16.18 MB at 100 KB/s example. It recommends
considering 0005's streamed delivery and seek-generation drain/preserve
behavior, revisiting the total deadline, and exposing timeout/byte-progress
diagnostics. CDN peer/cache/source and version differences remain explicit;
the report does not attribute every Code 60 solely to the 45 s deadline.

Signed URLs, query/header values, device identifiers and raw private logs were
omitted. The reviewed comment body and read-back receipts are retained in
`.build/hybrid-7.36.0-promotion-20261016/issue732-reopen-20261016/`.
The body SHA-256 is
`1057a4821320cd91a41bc7963063ac0c2f0faf2b431205658808ab56100cae49`.

## Formal Hybrid upgrade and patch retirement: 2026-10-16

The user authorized promoting the accepted 7.36.0 candidate, retiring patch
0005, and fixing `heldSourceConnection = true` in Hybrid. After the unchanged
0001 failed at `Package.swift:38`, the user explicitly approved its minimal
dependency-context refresh and archiving the old non-series HLS diagnostics.
That decision preserves 0001's existing sibling-local dependency responsibility.
Patches 0002 and 0004 remain byte-for-byte unchanged.

The official remotes were freshly queried for both exact tag commits:

| Dependency | Formal version | Official commit |
| --- | --- | --- |
| AetherEngine | 7.36.0 | `c6365cc3c8850bdb670654ca26dcd21f73670875` |
| FFmpegBuild | 3.7.1 | `013c48bd4d3073428f31cade039ec4ed958d0ceb` |

FFmpegBuild 3.7.1 follows the unpatched upstream AetherEngine requirement.
`Versions.env`, detached submodules, staged root gitlinks, active series and
manifest agree. No new branch, worktree or patched upstream commit was made.
The approved old local diagnostic state is preserved as a binary diff plus
all 13 modified/untracked file contents under the ignored promotion evidence
directory; it was not silently discarded or transplanted into 7.36.0.

`HybridPlaybackPlan.make` now always sets the public option before the single
production engine load. Manifest preparation preserves it, and foreground
reload retains Aether's loaded options. Admission diagnostics expose the
requested flag. Existing admission and manifest-preparation regression tests
now assert that the policy survives those boundaries.

This setting covers the playback reader and AE#268 finite HEVC MPEG-TS HLS
ingest. Native AVPlayer remote HLS, admission requests, subtitles and independent
analysis retain their own network owners; this is not a global HTTP-version
override. No retry, fallback or provider was added. The old HEVC
`forceAVKitProxy` override was removed separately: both initial binding and
later player publications now prefer Aether's actual `currentAVPlayer`.
`nativeRemoteHLS=false` remains the HEVC TS-to-fMP4 ingest choice, independent
of the AVKit presentation route.

Both complete `Scripts/apply-patches.sh` runs passed resolve, build, all 95
Hybrid tests (two existing external-golden-fixture skips, zero failures), and
the generic tvOS build. Their complete patched states matched:

- AetherEngine: `560fb854a280fb9c9bd0fd27d403f9da0ae98c2c29a198d8706407fa7a185b51`;
- FFmpegBuild: clean tree / empty diff SHA-256 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`.

The Syncnext app built successfully using Xcode MCP on
`Any tvOS Simulator Device (arm64)` against this exact local Hybrid checkout.
Its generated package-lock change was saved as validation evidence and its
previously clean checkout restored; no consumer source change is included.
The root smoke project then hit only its unset development-team signing
configuration in Xcode MCP. The narrow fallback builds unsigned and signs
with the existing Study-TV-enabled profile.

Fresh current-plugin local checks also passed for both the original HEVC ONE
source and the H.264 movie: HTTP 200 playlist/complete first segment, then
successful sampled A/V decode. These Mac checks do not establish sustained
playback on the physical TV.

The 7.36.0 proxy control (before removing the HEVC presentation override)
passed startup, 10-second seek and SegmentCache PCM. Its two physical frames
advanced from 01:40 to 01:50, although the proxy status still said
`waitingToPlay` and showed a spinner. Run:
`764a7821-287a-4474-893a-d80fe147d28f`.

The subsequent native run `0be5b133-7b5c-4766-bb57-a8137eb7b13a` reported
`nativePlayerPresent=true proxyCreated=false`. It advanced 2.000 seconds at
startup, landed exactly at 10.000 seconds, and advanced 2.021 seconds afterward.
PCM returned 27 buffers / 248832 frames covering 0.000 through 5.184 seconds.
However, ingest connection `vod#3` then logged `NSPOSIXErrorDomain Code=60`
and a terminal timeout. Producer restarts repeated around source PTS 19.62.
All four subsequent screenshots remained at 00:19 with the same video frame;
the late status was `failed`. The smoke app's earlier PASS banner and
"playback remains active" text stayed visible, so that banner is explicitly
not proof of continued playback.

Both runs used the production Hybrid option `heldSourceConnection=true`, and
the actual connection logs show `protocol=http/1.1`. This late failure cannot
be described as HTTP/2 negotiation. Source comparison identifies two relevant
differences for the reference experiment: the 7.36 transport returns a complete
segment body before ingest appends it, while 0005 streams body chunks and can
drain a superseded reader generation without discarding its socket. This is
code evidence, not yet a causal attribution of the live CDN timeout.

After the routing edit, all 95 Swift tests passed again (two existing fixture
skips, zero failures). The unsigned generic-tvOS smoke build passed. The
Syncnext consumer's Xcode MCP build reported `Missing package product
'SyncnextHybrid'` even after CLI resolution and workspace reopening; the
narrow CLI generic tvOS Simulator build succeeded. The consumer's generated
lockfile was saved as evidence and its clean checkout restored. An initial
smoke launch failed before app code because the manual signing helper omitted
the root debug dylib; all nested code was then signed and independently
verified before the native run above.

The isolated reference checkout is
`.build/hybrid-0005-baseline-20261016/` at detached root commit
`2b029f9b6d02e91c33f90a0cffc2c46749b73081`. It uses AetherEngine 7.33.2 /
FFmpegBuild 3.7.0 and the exact checked-in 0005 SHA-256
`9cb48dfdff84aa917a0ca89833c37d12295246460b4b88e8ea1a5fa0ed4eb8e3`.
Only Hybrid's current presentation rule, held-connection option and matching
test assertions are carried over, so both comparisons request native player
presentation. This is a historical engine+patch reference, not a one-variable
proof about 0005. The original patch does not apply unchanged to 7.36.0;
the failed read-only check is preserved and no 3-way or manual port was made.

### Isolated 0005 pilot and paired comparison

The isolated rebuild passed the unchanged four-patch series, all 95 Hybrid
tests (two existing fixture skips), generic tvOS compilation and the signed
smoke build. Its first device attempt failed at source admission with HTTP
404; a Mac check independently received an invalid/expired authorization
message. No 0005 transport result is attributed to that attempt.

After a new call to the plugin's actual `Player()`, the same URL identity
again passed HTTP 200 and sampled local A/V decode. This establishes restored
reachability, not issuance of a different signature. Pilot run
`75b559ca-c552-4f51-9487-95b4ba30a382` started at 04:10:20 UTC, became ready
at 04:10:24, landed the ten-second seek at 9.880 at 04:10:28, and passed the
short PCM/playback assertions at 04:10:31. Physical frames at seek +172 and
+211 seconds showed native playback at 03:00 and 03:39 with different scenes.
The pilot therefore supplies a working historical reference for the original
ONE reproduction; it does not by itself explain the earlier 7.36 timeout.

The user then requested at least three paired rounds on three different
videos. The formal design uses distinct titles, with both versions testing
the same episode in each pair and order alternating 7.36/0005, 0005/7.36,
7.36/0005. Each arm freshly calls the actual plugin. The initial design required a
full first segment and sampled local A/V decode per arm. After repeated
16 MB prefetches both warmed content and encountered slow transfers, later
arms reuse their title pair's complete decoded sample only after checking
the fresh URL, headers, playlist tags and every nested media resource path.
A fresh HTTP 200 playlist is required before those launches. Failed fresh
full-body probes remain recorded as failures; they are not relabeled passes. Both binaries have byte-identical Hybrid playback-plan, native-binding
and smoke-observation source. Every arm requests native AVPlayer presentation,
`heldSourceConnection=true`, ten-second seek, front PCM 0–5 seconds and at least
120 seconds of post-seek observation. The new smoke observer records phase/time
about once a second and marks a later failure as FAIL without pausing or retrying.

The selected sources are `剑来第2季` episode 01 (HEVC 3840×1608), `牧神记`
episode 01 (HEVC 3840×2160), and `仙逆` episode 162 (HEVC 3840×1632). `仙逆`
episode 01 was inspected and rejected from this experiment because its actual
video is H.264. All three admitted sources are finite query-wrapped MPEG-TS
HLS with AAC audio and use `cn1.ifn.watch`.

Three different titles and alternating order reduce repeated-content bias.
They do not constitute cleared-CDN-cache proof: local preflight necessarily
reads the first segment, and the second arm can benefit from the first arm's
requests. The engine/FFmpeg versions also differ, so the study is a historical
transport reference rather than an isolated one-patch causality experiment.

Live traffic is observed read-only through the user-invoked
`localclash-mcp-route-operator` skill. Rule/chain and per-flow byte counters are
correlated with app launch/seek windows, separating the Mac preflights from
the repeated Study-TV IPv6 source. No route, group selection, DNS, firewall,
runtime or proxy setting is changed. The formal plan and per-arm raw events,
safe summaries and physical observations are under
`.build/hybrid-7.36.0-promotion-20261016/comparison/` and
`localclash-analysis/`.

### Three-title paired results: 2026-10-16

All measurements below are from **書房電視**, using `hybridAVKit`,
`nativeAVPlayer`, `heldSourceConnection=true`, a ten-second seek, and front
PCM through SegmentCache. The three Hybrid host/observation source files have
identical SHA-256 values in the two checkouts. The signed binaries are fixed
throughout the comparison: 7.36.0 app SHA-256 prefix `0b594b50261b` / debug dylib
`9be140a7b09f`, and 0005 app prefix `ce241bbe6489` / debug dylib
`d57ba63b88e5`. The 0005 arm remains AetherEngine 7.33.2 with FFmpegBuild
3.7.0; the other arm is 7.36.0 / 3.7.1.

“Ready” is elapsed time from `run_started` to `session_attached`, before the
startup-progress assertion. “Advance at +120” subtracts the actual seek
landing position from the source time at seek +120 wall-clock seconds. The
failed third-title arm uses its terminal snapshot together with both late
physical frames; no synthetic +120 event is invented. Event timestamps have
one-second precision, so a reported zero-second seek latency is rounded.

| Title / actual order | Version | Ready | Seek landing / error | Advance at +120 | Late result |
| --- | --- | --- | --- | --- | --- |
| 剑来第2季 ep01, 7.36 → 0005 | 7.36.0 | 8 s | 10.000 / 0.000 s | 120.260 s | Playing; native frames 02:40 → 02:52, no spinner |
| Same episode | 7.33.2 + 0005 | 14 s | 10.000 / 0.000 s | 82.460 s | Actual video advanced; late second frame rebuffering at 01:43 |
| 牧神记 ep01, 0005 → 7.36 (plus retained 7.36 repeat) | 7.33.2 + 0005 | Not reached | Not performed | Unavailable | Readiness timeout after 151 s from run start; loading, duration 0 |
| Same episode, ingest repeat | 7.36.0 | Not reached | Not performed | Unavailable | HTTP/1.1 Code 60, then readiness timeout after 88 s; duration 0 |
| 仙逆 ep162, 7.36 → 0005 | 7.36.0 | 54 s | 10.000 / 0.000 s | 12.742 s, then failed | Failed at source 22.742 s / seek +70 s; both +122/+133 s frames frozen |
| Same episode | 7.33.2 + 0005 | 16 s | 10.000 / 0.000 s | 120.260 s | Playing; late native frames 02:10 → 02:21, different scenes |

The four runs that reached playback all returned 47 PCM buffers / 240640
frames, covering source 0.000–5.013 seconds. Seek latency was one timestamp
second in three of those runs and zero timestamp seconds in the first 0005
run. All four landed exactly at 10.000 seconds. PCM and the short PASS event
are separate evidence from sustained video playback.

The 7.36.0 `仙逆` run initially passed at 05:01:58 UTC, then emitted
`run_failed` at 05:02:40 with `stage=post_smoke_observation`. The UI correctly
changed to FAIL. Its upstream log identifies HTTP/1.1 `vod#3`, closed after
three requests with `NSPOSIXErrorDomain Code=60`, followed by the same terminal
ingest error. The generic user-facing `Source read failed (code -1)` therefore
has a correlated transport timeout in this run. It does not identify why the
origin delivered slowly or which network component imposed that behavior.

The second title has an additional preserved 7.36.0 attempt: run
`579a1a83-cb6f-4de0-8105-1e69085b4a60` failed with source HTTP 404 at
04:51:50, before ingest. It is excluded from transport-performance comparison,
not hidden as a passing attempt. The explicit repeat used the plugin again
and reached HTTP/1.1 ingest before the timeout in the table. A preparatory
exact-manifest-hash check also rejected a changed playlist without launching
the TV; inspection found unchanged tags and all 114 media paths but changed
nested `vCustomParameter` and `verify` query values. The outer source URL and
headers remained identical. The current plugin output was passed to the app, which fetched its own
playlist. The Mac playlist was retained for comparison; the harness did not
inject a cached segment-query list. Exact query-value equality between the
Mac and the TV requests was not established. These observations do not prove
that expiration caused the earlier 404.

Run and artifact mapping:

| Arm directory | Run ID | UTC start |
| --- | --- | --- |
| `comparison/arms/r1-736/` | `819f5799-8ca0-4aec-b74c-c5f742154de4` | 04:23:31 |
| `comparison/arms/r1-0005/` | `010d7939-bc4d-4f19-a097-61eaab22c87c` | 04:28:34 |
| `comparison/arms/r2-0005/` | `be0a7970-fc54-47c1-86bf-e6985bb0b3b3` | 04:44:27 |
| `comparison/arms/r2-736-repeat/` | `89f2cf0c-618e-4006-96a7-97b624d4a563` | 04:55:53 |
| `comparison/arms/r3-736/` | `b0c3550e-cc16-43c9-b917-3f883ca99124` | 05:00:33 |
| `comparison/arms/r3-0005/` | `0a39de64-3603-4f8c-bb8a-a16fe8096fe9` | 05:05:57 |

Each directory contains the launch contract, fixed build identity, parsed
structured events, transport evidence, measured metrics and two actual native
frames with `native-observation.json`. The excluded 404 attempt remains in
`r2-736/`; local preflight failures and no-launch preparations have separate
artifacts. The final own smoke process was stopped at 05:08:41.640 UTC after
both final screenshots; the isolated checkout and signed builds are retained.

### Traffic and local-source controls

Every observed Study-TV `cn1.ifn.watch` flow selected **Match → DIRECT**, with
chain `[DIRECT]`. Source attribution uses repeated launch/start/teardown
correlation and separation from the Mac source, rather than one coincident
connection. This establishes observed traffic selection, not a claim about
all future requests or all CDN-internal routing. Both playback ingests emit
HTTP/1.1 evidence. Admission and independent network owners are outside that
transport-policy claim; the Mac's default preflight did use HTTP/2.

| Pair / version | Dominant observed peer | Observed download delta / window | Interpretation limit |
| --- | --- | --- | --- |
| 剑来 / 7.36 | IPv6 `2a06:98c1:52::2cdf:970e` | 137399648 B / 118.562 s ≈ 1.159 MB/s | Samples inside seek → +120 |
| 剑来 / 0005 | Same IPv6 peer | 59526470 B / 117.885 s ≈ 0.505 MB/s | Samples inside seek → +120 |
| 牧神记 / 0005 | IPv4 `172.64.146.227` | 5133600 B / 25.021 s ≈ 0.205 MB/s | Only after readiness failed; initial window missed |
| 牧神记 / 7.36 repeat | IPv4 `104.18.47.182` | 4669499 B / 40.584 s ≈ 0.115 MB/s | First main flow disappeared around the HTTP/1.1 timeout |
| 仙逆 / 7.36 | IPv6 `2a06:98c1:52::2cdf:970e` | 8078165 B / 63.507 s ≈ 0.127 MB/s | Seek-window samples; flow disappeared before +120 |
| 仙逆 / 0005 | IPv4 `172.64.229.66` | 76663146 B / 101.054 s ≈ 0.759 MB/s | Seek-window subinterval; first sample was seek +17.549 s |

These are flow-counter rates including player read-ahead, backpressure and
idle time, not link-capacity or pure CDN-throughput measurements. Coverage
and peer differences are explicit. The first pair, where the dominant peer
was the same, favored 7.36.0; the third pair favored 0005 while the actual
peer also changed. IPv4 was slow in the second pair and fast in the last arm;
IPv6 was fast in the first pair and slow in the third. Address family alone
therefore does not explain the measurements. No proxy or DNS reconfiguration
was performed.

The Mac independently reproduced substantial source variation. On the second
title's 16180032-byte first segment, default HTTP/2 probes timed out at 60,
60 and 120 seconds; the last acquired 11537742 bytes. An explicit IPv6 HTTP/2
probe returned segment HTTP 403. A persistent HTTP/1.1 IPv6 connection then
completed the entire segment in 1.217 seconds with successful A/V decode,
but the same profile's later request acquired only 9568256 bytes in 120.597
seconds. The latter remained a failed full-body check. This separates actual
content decodability from current origin availability and does not isolate
HTTP version, address family or connection reuse as the sole cause.

Early failed second-title Mac probes overlapped the first 0005 app's
continued traffic after its measurement window. That app was stopped before
the later 04:49 HTTP/1.1 probe, which was still slow with no TV playback.
An off-arm catalogue/Player preparation also overlapped 04:23:33.639–35.829
of the first 7.36.0 startup; the later third-title full-media probe occurred
after that arm's observation boundary. These preparation overlaps are
retained as limits on startup and early preflight interpretation.

Three different titles, an initial alternating order, explicit current-plugin
resolution, and sharing one complete local sample in later pairs reduce
repeated-prefetch bias. They do not prove a cold CDN cache. The second version
in a pair can still benefit from the first version's traffic, signed nested
queries can change, actual remote peers differ, and the second title required
an explicit repeat. The live comparison cannot be promoted to a controlled
single-patch causal result.

### What 7.36.0 and 0005 actually implement

| Boundary | Exact historical 0005 reference | AetherEngine 7.36.0 with held connection |
| --- | --- | --- |
| Ingest transport | Reader-owned `PersistentHTTP1Session` for query-wrapped segments | Reader-owned `PersistentHTTP1Transport`, pooling reusable idle origin connections |
| Segment delivery | `streamSegment` feeds body chunks to `QueryWrappedSegmentSink` as they arrive | `ingestSequentially` awaits a complete response `Data`, then calls `append` |
| Probe/seek cancellation | `cancelSessionOnTaskCancellation=false` can drain a superseded response to preserve the socket | A cancellation during the body retires that connection; a later request opens a fresh one |
| Timing policy | 30 s per-read timeout; no 45 s wall-clock exchange deadline in this session | 30 s per-read timeout plus a 45 s total exchange deadline |
| Protocol | Raw HTTP/1.1 | Raw HTTP/1.1; actual AE#732 connection logs confirm it |

Thus 7.36.0 supplies the public protocol choice and AE#733 admission fix but
is not byte-for-byte equivalent to 0005's streamed-body/cancellation behavior.
For scale, a 16.18 MB segment arriving at 0.10 MB/s needs about 162 seconds;
it cannot complete within a 45-second total exchange ceiling even if bytes
keep arriving. This is a code-based consequence, not proof that this ceiling
alone caused every observed timeout. The slow delivery itself remains
unexplained by these logs.

The reference patch's unchanged apply check fails on 7.36.0. No manual port,
3-way application, transport-policy workaround, route change or production
fallback was introduced. The original requested comparison is complete;
**formal Hybrid 7.36.0 promotion remains unaccepted**, and the isolated 0005
reference is retained for follow-up diagnosis. No commit, push or release was
performed by this comparison. Fresh final process inspection at 05:13:35 UTC
confirmed zero own smoke processes on the Study TV. The traffic worker's final
read at 05:09:27 found zero scoped flows; its safe structured synthesis is
`localclash-analysis/comparison-final.safe.json`, with 399 observation rows in
`formal-transfer-counters.csv`. A fresh repository check verified the active
patch hashes, exact main/reference pins, reverse checks for 0001/0002/0004,
identical host sources, clean Syncnext consumer and `git diff --check`.

Evidence root: `.build/hybrid-7.36.0-promotion-20261016/`.

## Latest AE#733 physical-device acceptance: 2026-10-16

The current registered ONE configuration, `txml.js` and `one_new.js` were
fetched before each launch, and the plugin's actual `Player()` supplied the
original episode's URL and headers. They matched the locally decoded source.
The original candidate's direct Aether load used `autoplay: false` and the
plugin headers; `heldSourceConnection` retained the upstream default `false`.

Only 書房電視 (AppleTV6,2, tvOS 26.6) was installed and launched. The signed
app binary SHA-256 was
`75cc2ac94efc70f307c123f8098f878c1358b50e6afb54392a65ab258536ede8`.
It was preserved before adding temporary request tracing, then reinstalled
unchanged for the final control. The trace additions were removed from the
candidate engine sources before that control.

| Check | Original signed-app control result |
| --- | --- |
| Run ID | `52b937b0-5dcf-4060-97a9-b38fe2c03048` |
| Start / terminal, Asia/Shanghai | 11:04:43 / 11:05:08 |
| Terminal | `run_passed` |
| AE#733 / AE#268 | Forward-only playlist identified; finite HEVC TS ingest entered |
| Backend / video / duration | native / 3840x2160 / 1203.284 s |
| Startup progress | 2.000 s |
| Seek target / landing / error | 10.000 / 9.880 / 0.120 s |
| Strict post-seek progress | 2.020 s |
| Final post-seek progress / media time | 12.120 / 22.000 s |
| Native presentation | PASS overlay, different actual video scenes at 00:00:58 and 00:01:08 |

The initial run `f678cb80-7701-4eab-97da-df22d6270129` started at 10:52:40
and failed at 10:54:10. It reached the AE#733 classifier and AE#268 ingest,
then logged `HLSVODIngest terminal: NSURLError -1001 from cn1.ifn.watch`.
The public failure was `Source read failed (code -1)`; playback remained at
zero and seek was not executed. Native capture confirmed that terminal FAIL.

A subsequent observation-only build recorded request start, response,
received bytes, completion and URLSession transaction metrics. Its run
`3fad209d-87d6-4d6b-9416-3e91daa48bc2` passed at 11:02:30 with the same
startup/seek/progress metrics. Its first four full segments returned HTTP 200
and completed in 0.917–0.994 s over a reused HTTP/2 connection. Both captured
native scenes changed as time advanced from 92 to 105 s. No timeout,
concurrency, URL, headers or source transport setting was changed. The
original-binary control above also passed after removing that tracing.

These successful runs support a transient transfer-failure interpretation;
they do not identify whether the earlier timeout arose at the device,
connection, edge or origin, or establish HTTP/2 as its cause. A separate Mac
recheck after the failure still downloaded the playlist and complete first
segment with HTTP 200 and decoded 47 video frames plus audio over 2.000 s.

The poor error is explained by the inspected code path:
`HLSVODIngestReader.fail` logs the NSError but retains only a failed Boolean;
`read` returns `-1`; the demuxer/producer pass that integer onward; and
`AetherEngine+Loading` publishes the generic reason with that integer.
The original NSError domain/code, request identity and transfer stage are not
preserved in the public playback error. That error-propagation defect is
identified; no production error API or recovery policy was changed here.

Evidence directories under `.build/ae733-validation-20261015/`:

- `device-20261016-1046/`: original failure, native terminal, and post-failure Mac decode;
- `diagnose-20261016-timeout/`: request metrics, observation-only source diff and preserved original signed app;
- `control-20261016-original/`: unchanged-binary PASS events, identity, native screenshots and observation JSON.

## Separate AE#732 transport-policy acceptance

The [maintainer's release comment](https://github.com/superuser404notfound/AetherEngine/issues/732#issuecomment-6117178326)
states that the persistent HTTP/1.1 ingest transport shipped in 7.35.0 under
`heldSourceConnection`. The 7.36.0 `LoadOptions` documentation and
`routeThroughHLSVODIngestIfPossible` confirm that it defaults to `false` and
is passed to the ingest's `persistentHTTP1` selector. Thus the default-path
AE#733 result above did not exercise AE#732's opt-in policy.

For the separate ONE run, the exported smoke host explicitly sets
`options.heldSourceConnection = true` and emits that setting before load.
`AVIOReader`, `PersistentHTTP1Transport`, `HLSVODIngestReader`,
`BoundedPlaylistFetch` and `HLSCarriageProbe` were rechecked byte-for-byte
against official 7.36.0. The engine transport implementation and patch series
were not changed. Protocol and cross-request reuse were established from
the upstream `AE#732 connection` open/close/request-count log records, the
unchanged sequential ingest and the produced media window.

Evidence: `.build/ae733-validation-20261015/ae732-20261016-http1/`.

| Check | Explicit AE#732 policy result |
| --- | --- |
| Run ID | `e98ee3c9-7a49-46c3-b799-a5a2fb8e55ea` |
| Start / terminal, Asia/Shanghai | 11:10:13 / 11:10:40 |
| Requested policy event | `held_source_connection: true` |
| Terminal | `run_passed` |
| Backend / video / duration | native / 3840x2160 / 1203.284 s |
| Startup progress | 2.000 s |
| Seek target / landing / error | 10.000 / 9.880 / 0.120 s |
| Strict post-seek progress | 2.020 s |
| Final post-seek progress / media time | 12.020 / 21.900 s |
| Native presentation | Actual scenes changed; PASS/playing at 00:02:15 and 00:02:28 |

The unmodified upstream logger emitted:

```text
[HLSVODIngest] AE#732 connection vod#1 open https://cn1.ifn.watch:443 protocol=http/1.1
[HLSVODIngest] AE#732 connection vod#1 https://cn1.ifn.watch:443 closed after 3 requests reason=cancelled
[HLSVODIngest] AE#732 connection vod#2 open https://cn1.ifn.watch:443 protocol=http/1.1
[HLSVODIngest] AE#732 connection vod#2 https://cn1.ifn.watch:443 closed after 2 requests reason=cancelled
[HLSVODIngest] AE#732 connection vod#3 open https://cn1.ifn.watch:443 protocol=http/1.1
```

This establishes HTTP/1.1 and multiple requests per connection. The producer
uses this upstream pool sequentially, and no additional connection opened
while the final media window reached 130 s and native playback continued
past 148 s across multiple 10 s source segments. Together these establish
cross-segment reuse for this bounded ONE run. The final live connection's
request count is emitted only on close; no exact final count is claimed.
Cancellation/reposition can replace a connection, as the upstream policy
documents. No `origin transport: h2` appeared in this run's complete console.

The enabled run used no temporary request metrics and changed no engine
transport code. `ae732-connection-evidence.log`, `result-summary.json`,
`smoke-policy.diff` and `upstream-source-verification.json` preserve this
distinction. This accepts the source-specific protocol/reuse and playback
contract exercised here; it does not qualify all redirect, stale-connection,
TLS or origin-change edge cases in the proposal.

Device console attachments were bounded with `devicectl --timeout 180`.
Their later command-timeout exit is an attachment limit, separate from the
app's earlier `run_passed` or `run_failed` event. It is not classified as
another source-network timeout. The native screenshots establish the app's
visible playback state during the observation window.

## Latest local availability recheck: 2026-10-16

At approximately 10:41 Asia/Shanghai, the registered ONE configuration and
both declared scripts were fetched again. The current `Player()` was executed
for the original reproduction entry. For the movie, the current `Episodes()`
and `Player()` were executed again. The plugin's emitted URL and HTTP headers
were used without DNS, protocol, proxy, or URL overrides.

| Source | Playlist / first segment | Finite playlist | Actual first-segment media | Local A/V decode |
| --- | --- | --- | --- | --- |
| Original ONE reproduction | HTTP 200 / HTTP 200 | 120 query-wrapped segments, 1203.285 s | HEVC 3840x2160 + AAC stereo, 48 kHz | PASS: 47 video frames, 2.000 s, ffmpeg exit 0, empty stderr |
| 火柴盒大电影 | HTTP 200 / HTTP 200 | 642 query-wrapped segments, 7705.166 s | H.264 1920x1080 + AAC stereo, 48 kHz | PASS: 58 video frames, 2.002 s, ffmpeg exit 0, empty stderr |

Both playlist and segment transfers completed over HTTP/2. The original
playlist body was 40,950 bytes and its complete first segment was 4,103,664
bytes; the movie's corresponding sizes were 235,720 and 2,069,504 bytes.
Both playlist responses omitted `Content-Length`, retaining the framing
relevant to AE#733. This is fresh source-reachability and sampled decode
evidence, not an AetherEngine playback, seeking, or whole-title verdict.

The current `one_new.js` SHA-256 remains
`4c4fee0cd89c31240f6aefe7fb1fd53800a0b28a2f376e926e9e765420dd4bcd`.
Source URL identities also remain the same as the earlier failing requests.
The prior HTTP 403 / Cloudflare 1034 failure did not reproduce in these
requests.

Evidence is under
`.build/ae733-validation-20261015/probe-20261016-1039/`:

- `resolution-summary.json` records the fresh script identities and cases;
- `original-local-validation.json`, `movie-local-validation.json` record
  playlist, segment, probe, and decode results;
- the corresponding `*-ffprobe.json`, `*-decode-progress.log`, and
  `*-decode.stderr` preserve the direct local-media evidence.

Raw URLs, header values, playlists and downloaded samples remain private,
local and untracked. This recheck did not operate either Apple TV.

## Upstream claim and diagnostic candidate

- [Maintainer explanation and fix](https://github.com/superuser404notfound/AetherEngine/issues/733#issuecomment-6143005272)
  identifies a playlist response with HTTP 200 and no known length. The
  forward-only reader did not classify its initial `#EXTM3U` bytes, so FFmpeg
  received playlist text as container bytes.
- Fix commit: `398fc5b00cd013353ca235418fb0253b4acdbd4f`.
- [Official release 7.36.0](https://github.com/superuser404notfound/AetherEngine/releases/tag/7.36.0)
  includes AE#733. The official remote resolved the release tag to
  `c6365cc3c8850bdb670654ca26dcd21f73670875`.
- FFmpegBuild resolved to `3.7.1`, matching the candidate's upstream package
  requirement. The validation host uses that same remote package identity.

The candidate is a source export under the current checkout's ignored
`.build/ae733-validation-20261015/candidate/` directory. No Git branch or
worktree was created or switched. The production `Versions.env`, gitlinks,
patch series, and existing patched submodule checkout were retained.

The exported candidate applies the existing `0002` and `0004` unchanged only
to compile the regular HybridSmokePlayer and its Hybrid dependency. Patch
`0005` is deliberately absent, including its early QueryWrapped admission
and persistent HTTP/1.1 transport. This is therefore not a completely pristine
upstream tree. The exercised mode is `aetherEngine`, which constructs a fresh
engine and calls `engine.load(url:options:)` directly.

`AVIOReader.swift` is byte-identical to the official 7.36.0 archive and contains
the AE#733 forward-only classifier. The candidate ingest has neither the
downstream `queryWrappedOnly` marker nor `persistent_http1`. The smoke host's
logger additionally forwards upstream AVIOReader and AE#154 messages; the
fixed progress and seek requirements were not changed.

## Historical reproduction recovered

The session search covered Asia/Shanghai
`[2026-10-01T00:00:00+08:00, 2026-10-16T00:00:00+08:00)`, excluding the current
validation chat. Both metadata and narrowed scans had
`truncated_sessions=0`. Four root chats and all six contributing rollout
files were directly read; the original failure, later success, and interrupted
long seek were independently spot-checked.

Relevant root chats:

- `01a1257b-c75f-7462-bb81-619f267ecb2a`: original ONE failure and subsequent
  downstream transport experiment, across three rollout segments.
- `01a12d07-93c7-70a0-8fc9-998cf62a2782`: corrections to the original issue's
  causal attribution and candidate identity.

The failing historical candidate was 7.33.2 / `e7afcfad`, with patches `0001`,
`0002`, and `0004`, but without `0005`. It was not pristine upstream 7.33.2.
The claim that FFmpeg's segment-extension check had caused the failure was
subsequently withdrawn. The direct host uses the URL load API, not a custom
reader.

The recovered ONE episode entry previously resolved to a finite HEVC
3840x2160 source with 120 query-wrapped TS segments and duration 1203.284 s.
Its smoke recipe is `aetherEngine`, a `User-Agent` header, and a 10 s seek.
The later downstream `0005` run passed startup, seek, and strict post-seek
progress. A requested seek distance of at least 15 minutes was interrupted
before its landing and continued playback were verified.

## Historical ONE resolution: 2026-10-15

The repository-owned `tools/resolve-one-play-url.mjs` in
SyncnextPlugin_official was called before device launches to request the
episode's `/one_play_json_new` endpoint and obtain its `playurl`.

An initial device attempt reused the historical User-Agent. After discovering
that the current `one_new.js` declares a different value, the current script
was downloaded and its actual `Player()` function was executed with the same
episode entry. Its `$http.fetch` request was performed, and its
`$next.toPlayerByJSON` output supplied both the URL and headers for the final
device run. This final run supersedes the historical-header attempt.

- Current script SHA-256:
  `4c4fee0cd89c31240f6aefe7fb1fd53800a0b28a2f376e926e9e765420dd4bcd`.
- Header names: `User-Agent`; values are not recorded here.
- Source identity:
  `bba905d5eb0a1cc410ac5242ab47b447a31808457d5f06ceb0687aeae04cecd4`.
- Playlist host: `cn1.ifn.watch`.
- The current plugin returned the same URL identity as the historical run.
  A fresh resolver request alone does not establish that a new signature was
  issued or that the returned resource is reachable.

A Mac request with the current plugin's header and
`Range: bytes=0-33554431` received HTTP 403, a 17-byte text body
`error code: 1034`, and no playlist. Separate IPv4/IPv6 and HTTP/1.1 diagnostic
requests with the earlier header also returned 403; those are diagnostics,
not changes to the player's transport policy. No routing configuration was
changed.

## Historical build and physical-device result: 2026-10-15

Xcode MCP discovered the project and eligible destinations first. Its build
attempts failed on package-product resolution and provisioning configuration.
The narrow fallback used `xcodebuild -resolvePackageDependencies`, followed by
a Debug build for `generic/platform=tvOS` with `CODE_SIGNING_ALLOWED=NO`.
That build completed successfully. The resulting app and embedded dynamic
items were signed with the existing development identity and a valid profile
that includes the study-room Apple TV. `codesign --verify --deep --strict`
passed.

Only **書房電視**, tvOS 26.6 / AppleTV6,2, was installed or launched. Its
destination UDID was `771d28ce0d2fe7b0ac1a9fa5d73424b89b54c8a2`. The first
launch was rejected because the device was asleep. The workspace-approved
`control_study_tv.sh ON` command woke it before subsequent launches.

Original-episode current-plugin run:

| Evidence | Observed result |
| --- | --- |
| Run ID | `3fbcc53e-c168-48cd-b3cb-ec68bc2bae4c` |
| Start | 2026-10-15 17:19:30 Asia/Shanghai |
| Terminal event | `run_failed`, 17:19:31 |
| Mode | `aetherEngine` |
| Error code | `aether_source_load_failed` |
| Error message | `Origin answered HTTP 403 for the source` |
| Backend / AVPlayer | `none` / absent |
| Time / duration / video size | 0 / 0 / 0x0 |
| Engine chain | Ranged and unranged source requests refused with 403; typed open failure |
| AE#733 / AE#268 markers | Neither reached |
| Native screen | Red FAIL overlay with the same HTTP 403 message; no video content |

The engine's own existing refusal behavior remains visible in the complete
console log. The host did not change mode, source, or player after failure.

Xcode's interaction tool could not select the physical Apple TV and offered
only Simulator destinations. Native screenshots were instead captured using
the repository-owned Study-only screenshot runner. The final 1920x1080 image
was directly inspected. A native hierarchy was unavailable.

## Historical alternate-title checks: 2026-10-15

A fresh ONE configuration and catalogue were fetched through the registered
plugin entry. The configuration declares `txml.js` followed by `one_new.js`.
Its current `Episodes()` and `Player()` functions resolved these additional
entries with the current User-Agent:

| Entry | Source SHA-256 | Local playlist result |
| --- | --- | --- |
| 我不是大师, episode 01 | `17a99473199a96133e017ba483e6be1c75bc6395830bb6a5a4ea586f653609cb` | HTTP 403, both Range and ordinary GET |
| 火柴盒大电影, selected from the movie category, page 1 | `09a85746fa4c3aee8d1779009e1fb9729ac18265859e6a29e33364aab54dce61` | HTTP 403, both Range and ordinary GET |

Both URLs differ from the original episode and use `cn1.ifn.watch`. Every
local response above contained the 17-byte text `error code: 1034`, not an
HLS playlist. Consequently no media segment was acquired or decoded, and
local playability has not been established.

The alternate episode was also launched on the Study TV before adopting the
explicit local-first prerequisite. Run
`b7cb5c99-1551-4102-84dd-0a519e4e0b36` started at 17:28:46 and failed at
17:28:47 with the same typed source HTTP 403 error, no backend, and zero
duration. Further device runs are gated on obtaining a valid playlist and
demonstrating media decode on the Mac. The movie was not launched on the TV.

The existing Arc CDP session was reused for an independent local browser
observation. At 17:37:16, even the public `https://cn1.ifn.watch/` page showed
Cloudflare **1034 Edge IP Restricted**, stating that the host resolved to an
IP unavailable to the website owner. Cloudflare's
[1034 documentation](https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-1xxx-errors/error-1034/)
describes edge-IP validation and associated DNS/account configuration causes.
This bounds the observed failure to the HTTP/front-door surface; it does not
establish a corrupt media file or an AE#733 regression. DNS and routing need
separate evidence before attributing responsibility.

Google and Cloudflare public DNS-over-HTTPS both returned
`cn1.ifn.watch -> cf.fastcf.xyz -> 172.64.229.235`. At 17:44:18, a single Mac
request for the movie's original HTTPS URL, retaining the plugin headers and
using only per-request `curl --resolve` for that IP, connected to
`172.64.229.235` and still returned HTTP 403 with the same 17-byte 1034 body.
Certificate verification remained enabled. No system DNS or routing setting
was changed. This check did not recover a valid playlist. localClash's
compiled route, loaded route and active-traffic layers were not independently
established, so no direct/proxy attribution is claimed.

Additional local evidence:

- `one-alternate-resolution.json`, `one-alternate-preflight-summary.json`;
- `one-device-run4-alternate-events.json`;
- `one-movie-matchbox-resolution.json`,
  `one-movie-matchbox-preflight-summary.json`;
- `one-local-alternatives-summary.json`, `one-arc-local-frontdoor.json`;
- `one-local-public-dns-check.json`.

## Evidence and remaining acceptance

Local evidence is under the ignored `.build/ae733-validation-20261015/`:

- `candidate-identity.json`, `candidate-patch-check.json`,
  `fresh-verification.json`;
- `package-resolve.log`, `unsigned-build.log`,
  `signature-verification.log`, `install-study.json`;
- `one-current-plugin-resolution.json`,
  `one-current-preflight-summary.json`;
- `one-device-run3-current-plugin-events.json` and the private full console;
- `native-observe-run3-current-plugin-fail.png`,
  `native-observation-run3-current-plugin.json`.

Raw request URLs, header values, script contents and full runtime logs remain
local and untracked. They are not publication artifacts.

The requested AE#733 ONE smoke acceptance **passed on 書房電視** on October 16
without `0005`, with the earlier transient failure retained above. AE#732's
explicit transport-policy check is recorded separately. This bounded smoke
does not establish whole-title reliability, playback to EOS, production
Syncnext App acceptance, audio output quality, or HDR panel mode. No dependency
release, push or plugin/API publication was performed. The later approved
dependency promotion and full Hybrid package checks, plus the authorized
issue comments and closures, are recorded separately above.


## Rollback to 7.33.2 + unchanged 0005: 2026-10-16

At the user's explicit request after AE#732 was reopened, the current Hybrid
checkout returned to the previous exact dependency/patch baseline. The root
branch remains `main` at `2b029f9b6d02e91c33f90a0cffc2c46749b73081`; no branch,
worktree, commit or release was created for this rollback.

| Item | Restored state |
| --- | --- |
| AetherEngine | 7.33.2 / `e7afcfad3973426a6ffff31fc111f6b1e5078061`, detached |
| FFmpegBuild | 3.7.0 / `9baf6d00611548ddfbbabda19493d9ff36d336c1`, detached |
| AetherEngine series | Unchanged original 0001, 0002, 0004, 0005 |
| 0005 SHA-256 | `9cb48dfdff84aa917a0ca89833c37d12295246460b4b88e8ea1a5fa0ed4eb8e3` |
| Root configuration | `Versions.env`, gitlinks, manifest and both package lockfiles restored consistently |
| Hybrid host behavior | Fixed held option, native AVPlayer preference and late smoke observation retained |

The original 0001 dependency context was restored together with 0005; no
patch was ported or rewritten. The final applied AetherEngine tracked diff
SHA-256 is `e10e5ff27e62d893ee4634a847f47c38cb42e4349ccfbed615d0e3c84cd6c9fb`.
Its added fingerprint source and all modified files match the existing
isolated 0005 reference. The Hybrid playback-plan/binding/admission/smoke and
matching test sources also remain identical to that reference.

Two fresh full `Scripts/apply-patches.sh` runs each passed dependency resolve,
Swift build, 95 tests (two existing external-fixture skips, zero failures),
and the generic tvOS build. Running the second time from the patched state
produced identical HEADs, tracked diffs and added-file hashes. The manifest
hashes and original patch identities passed verification.

The Syncnext consumer's Xcode MCP build on the generic arm64 tvOS Simulator
destination reported the same `Missing package product 'SyncnextHybrid'`
workspace-resolution failure seen earlier. The narrow CLI package resolve
and generic tvOS Simulator build then both passed against the local restored
Hybrid package. The consumer lockfile state was preserved/restored and its
checkout is clean. The temporary consumer workspace was closed afterward.
This rollback did not install or launch another physical-device run; the
prior dated 0005 device evidence remains a separate acceptance surface.

Preservation was verified rather than inferred:

- The existing `.build/hybrid-0005-baseline-20261016/` checkout has the same
  HEADs, tracked diffs, status and added-file hashes as before this rollback.
- Both retained signed comparison apps, 7.36.0 and 7.33.2 + 0005, still match
  their recorded executable/debug-dylib hashes and pass strict deep signature
  verification. Their derived-data locations and the three paired rounds are
  retained under `.build/hybrid-7.36.0-promotion-20261016/`.
- Before restoring the active pins, all 25 modified/new/deleted file entries,
  root index/worktree diffs, submodule states and complete modified/new file
  contents of the 7.36.0 candidate were saved with SHA-256 values in
  `rollback-7.33.2-20261016/candidate-7.36.0/`. This is a reconstruction snapshot
  against the recorded unchanged root commit, not a new checkout. All saved
  content hashes were checked again after the rollback.

Upgrade acceptance is **deferred until the upstream AE#732 transport fix is
available in an applicable candidate**. That candidate must be requalified
for startup, seek, at least 120 seconds of continued playback, actual native
video and PCM, including the original source and the different-title
comparison. The earlier HTTP/1.1/reuse PASS alone does not authorize retiring
0005. No automatic upgrade or further upstream message was performed here.

Fresh verification and full logs are in
`.build/hybrid-7.36.0-promotion-20261016/rollback-7.33.2-20261016/`, including
`final-verification.json`, both replay states/logs and the consumer MCP/CLI
results. `git diff --check` passed; unrelated host work and all investigation
artifacts remain preserved.

# mask_compare

vision 系統的**應用層**：比對兩個分割 mask，在 2D 影像上相差多少 pixel。架構決策見 [vision_system#1](https://github.com/ycpss91255-lab/vision_system/issues/1)（D39、D40、D41）。

## 用途

量出兩個分割結果在影像上的 pixel 差距，例如「零件」與「它該放的位置」相差多少。

| 情境 | 說明 | 狀態 |
|---|---|---|
| 同一張影像裡的兩個不同物體 | 例如零件與它該放的位置，量兩者相差多少 pixel | 第一版 |
| 同一個物體在兩張影像中 | 例如參考圖與目前畫面，量物體偏移多少 pixel | 之後再做 |

核心不假設兩邊來自同一張影像；只有「不重疊面積」要求兩邊 mask 尺寸相同（逐 pixel 比較），中心點不需要。所以第二種情境（兩張影像，甚至解析度不同）之後可以直接沿用。

## 在系統中的位置

- 輸入：兩個 mask，來自分割後端（例如 seggpt）。請求帶兩組範例，由 [pipeline_scheduler](https://github.com/ycpss91255-lab/pipeline_scheduler) 各跑一次分割，兩個結果都到齊後送進來（D40）。
- 只處理 2D pixel。3D 位置的比對在 [pose_compare](https://github.com/ycpss91255-lab/pose_compare)（D41）。
- 用 Rust 寫（D31）。核心不綁 ROS，ROS 2 只作為最外層的通訊方式（D9）。
- 用 `module.toml` 宣告自己的輸入與輸出，資料型別引用 [vision_interfaces](https://github.com/ycpss91255-lab/vision_interfaces)（D32、D35）。
- 透過 pipeline_scheduler 的整合套件 `pipeline_scheduler_step` 接受排程器的指令，並回報步驟狀態。

## 輸入與輸出

| 方向 | port | 型別 | 說明 |
|---|---|---|---|
| 輸入 | `target` | `vision_interfaces/msg/SegmentationResult` | 範例 A 的分割結果 |
| 輸入 | `reference` | `vision_interfaces/msg/SegmentationResult` | 範例 B 的分割結果 |
| 輸出 | `result` | `vision_interfaces/msg/MaskComparisonArray` | 每個請求一則，內含每一對物體的 `MaskComparison` |

- port 與型別宣告在 `module.toml`（pipeline_scheduler `doc/contract.md` 第 2 章）；不讀任何請求參數，所以沒有 `[request_params]`。
- topic 預設為 `~/input/target`、`~/input/reference`、`~/output/result`，由參數 `topics.*` 決定（見「參數與預設值」）。
- 兩個輸入以 `header.request_id` 配對；輸出的 `header`（`request_id`、`stamp`、`frame_id`）照抄 `target` 的。`prompt_name_a`、`prompt_name_b` 分別取自 `target`、`reference` 的 `prompt_name`。
- 每個物體的 mask 只接受 mono8，**任何非 0 值都算前景**（vision_interfaces 規定為 0／255）；每列 `step` 個位元組，前 `width` 個是 pixel，其餘為 padding，不讀。
- 失敗不放在輸出訊息裡，由排程器的步驟狀態回報（見下方「排程器指令與步驟狀態」）。

### 核心結果與訊息欄位的對應

訊息格式依 [vision_interfaces#1](https://github.com/ycpss91255-lab/vision_interfaces/issues/1) 的約定。每一筆核心 `Comparison` 對應一個 `MaskComparison`，依輸出順序放進 `MaskComparisonArray`。

| 核心欄位 | `MaskComparison` 欄位 | 說明 |
|---|---|---|
| A 邊的 `MaskSet.label`、`a_id` | `prompt_name_a`、`instance_id_a` | 這一對中 A 物體是誰 |
| B 邊的 `MaskSet.label`、`b_id` | `prompt_name_b`、`instance_id_b` | 這一對中 B 物體是誰 |
| `centroid.a`、`centroid.b` | `centroid_a`、`centroid_b` | `geometry_msgs/Point`，x、y 為 pixel 座標，z 固定為 0 |
| `boundary.hausdorff`、`boundary.gap` | `boundary_hausdorff`、`boundary_gap` | pixel |
| `centroid` 的 `dx`、`dy`、`distance`，`non_overlap_pixels`、`overlap_pixels`、`a_pixels`、`b_pixels` | 見 vision_interfaces 的 `MaskComparison` 文件 | |

沒計算的值（量法沒選）：核心 `Comparison` 的對應欄位為 `None`（`centroid`、`boundary`、`non_overlap_pixels`、`overlap_pixels`）；轉成訊息時浮點欄位填 NaN，整數欄位填 -1（整數欄位為 int64，所以能放 -1）。`a_pixels`、`b_pixels` 永遠有值。

### 無效的 mask

某個物體的 mask 無法使用時，**只跳過那個物體**，其餘照樣比較，並寫一筆 WARN log（哪一邊、`instance_id`、原因）。無效的情況：

- `encoding` 不是 `mono8`；
- `step` 小於 `width`；
- `data` 的長度不等於 `step × height`。

前景 pixel 數為 0 的 mask 是有效的，不跳過；它不算物體（見「邊角案例」）。

直接呼叫核心時，`Mask::from_mono8(width, height, data)` 的 `data` 必須剛好是 `width × height` 個位元組（逐列連續，沒有 `step` 與 padding），任何非 0 值都算前景；長度不符時回傳 `MaskError::DataLength`。node 會先依 `step` 去掉每列的 padding，再交給核心。

### 核心的錯誤

核心依下列順序檢查，遇到第一個錯誤就停止：

1. **沒有選任何量法**：設定錯誤（node 在啟動時就拒絕這種設定，見「參數與預設值」）。
2. **某一邊沒有物體**：說明是哪一邊（A、B 或兩邊）以及該邊的 `prompt_name`；兩邊都沒有時兩個都列出，A 在前。前景 pixel 數為 0 的物體不算物體。訊息例：`no object on side A (label "cup")`、`no object on both sides (label "cup", "bottle")`。
3. **兩邊 mask 尺寸不同**（**只在選了不重疊面積時檢查**）：A 的每個物體都和 B 的每個物體比較尺寸，與配對方式無關（`best_confidence` 沒選到的物體也算）；回報第一組不同的兩邊寬、高。訊息例：`mask size mismatch: A is 64x80, B is 8x8 (width x height)`。

node 不把第 3 項當失敗：兩邊 mask 尺寸不同時照常發布，`non_overlap_pixels`、`overlap_pixels` 填 -1，其他量法照算。

## 排程器指令與步驟狀態

node 由 [pipeline_scheduler](https://github.com/ycpss91255-lab/pipeline_scheduler) 指揮（`doc/contract.md` 第 5 章），訂閱 `<scheduler.node>/step_command`、`<scheduler.node>/wiring`，發布 `<scheduler.node>/step_status`。

| 指令 | 行為 |
|---|---|
| ONCE | 整合套件以 `header.request_id` 配對 `target` 與 `reference`，兩邊到齊才比對；逾時未到齊由套件回報 FAILED。比對後發布一則 `MaskComparisonArray` 並回報 DONE |
| CONTINUOUS | 從開始到 STOP（或被新的 CONTINUOUS 取代）之間，node 自己以 `header.request_id` 配對，每對到齊就比對並發布；處理失敗只寫 ERROR log，不回報 FAILED |
| STOP | 結束 CONTINUOUS，清空 node 自己的配對緩衝 |

ONCE 的結果：

- 成功：發布並回報 DONE；有物體因 mask 無效而被跳過時，以 `done_with` 回報 DONE，detail 列出跳過的項目（哪一邊、`instance_id`、原因）。
- 跳過無效 mask 後某一邊沒有物體：**不發布**，回報 FAILED，detail 指出是 `target`、`reference` 或兩邊，有跳過的項目也一起列出。訊息例：`no object on reference`、`no object on target; skipped: target instance 4: encoding rgb8 is not mono8`。

CONTINUOUS 的配對：

- 只在 CONTINUOUS 開始到結束之間收資料；ONCE 期間到的輸入不會被 CONTINUOUS 再處理一次。STOP 或新的 CONTINUOUS 開始時清空緩衝。
- 每個 port 各自最多保留 `scheduler.input_buffer` 個 `request_id`；滿了丟掉最舊的，並寫 WARN log。
- 同一個 port 收到相同 `request_id` 時以新的取代舊的，並寫 WARN log。
- 同一處的 log 每秒最多記一筆。

## 參數與預設值

預設值只寫在 `config/mask_compare.param.yaml`，並以 `schema/mask_compare.schema.json` 驗證；程式內不寫預設值（D46、D50）。行為上的選擇都可以調整，**預設輸出所有能提供的資料**（D35、D38）。

參數分層，後者優先：repo 的參數檔 < 部署參數檔（launch 參數 `deploy_param_file`，預設不用）< 啟動時的 `-p`。任何參數缺少或值不合法時，node 啟動失敗（非 0 結束碼），log 寫出參數名稱。帶 node 名稱前綴的 `-p <node>:<name>:=<value>` 對 node 無效，請用不帶前綴的 `-p` 或部署參數檔，見 [doc/node-spec.md](doc/node-spec.md)「參數分層」。

| 參數 | 意義 | 可選值 | 預設 |
|---|---|---|---|
| `metrics.centroid` | 中心點差距 | true／false | true |
| `metrics.boundary` | 邊界差距（`hausdorff` 與 `gap` 一起算） | true／false | true |
| `metrics.non_overlap` | 不重疊面積 | true／false | true |
| `pairing` | 任一邊有多個物體時的配對方式 | `all_pairs`、`best_confidence` | `all_pairs` |
| `topics.input.target` | `target` 的 topic | 字串 | `~/input/target` |
| `topics.input.reference` | `reference` 的 topic | 字串 | `~/input/reference` |
| `topics.output.result` | `result` 的 topic | 字串 | `~/output/result` |
| `qos.<input\|output>.<port>.<field>` | 各 port 的 QoS；`<field>` 為 `reliability`、`durability`、`history`、`depth` | `reliability`：`reliable`、`best_effort`；`durability`：`volatile`、`transient_local`；`history`：`keep_last`、`keep_all`；`depth`：≥ 1 的整數 | `reliable`、`volatile`、`keep_last`、10 |
| `scheduler.step` | 在排程器中的步驟名稱，部署時改成實際的步驟名 | 非空字串 | `mask_compare` |
| `scheduler.node` | 排程器 node 的完整名稱 | 以 `/` 開頭的名稱 | `/pipeline_scheduler` |
| `scheduler.wiring.enabled` | 是否接受排程器的 Wiring 公告 | true／false | true |
| `scheduler.input_buffer` | 每個 port 保留的 `request_id` 數 | ≥ 1 的整數 | 10 |

三種量法至少要選一種，全部關閉時 node 啟動失敗。`scheduler.*` 由 `pipeline_scheduler_step` 讀取。

`topics.*` 的值原樣交給 rcl：remap `-r ~/input/<port>:=...` 只在參數維持預設值時生效，`-p` 優先於 `-r`，見 [doc/node-spec.md](doc/node-spec.md)「topic 名稱覆蓋」。

### 參數 schema

`schema/<node>.schema.json` 以 JSON Schema draft-07 描述 `config/<node>.param.yaml`，格式見 [doc/node-spec.md](doc/node-spec.md)。在 devel-test 映像內以 `script/lint/param_schema.sh --repo .` 驗證（`just test` 和 CI 的 `gate` 都會跑）。

數值欄位預設接受 `.nan`、`.inf`、`-.inf`。不允許非有限值的欄位要標註 `"format": "finite"`，參數檔該欄位為 NaN 或 inf 時驗證失敗並寫出欄位名稱：

```json
"max_range": { "type": "number", "format": "finite" }
```

沒有標註的欄位不受影響，可以用 `.inf` 表示「沒有上限」。其他 `format` 值不檢查。

### 量法

- **中心點差距**：各物體前景 pixel 座標的平均值為中心點。輸出 A、B 兩個中心點，以及 `dx`、`dy`、`distance`。
- **邊界差距**：選了就同時輸出兩個量（D38）。距離以 pixel 中心計算，單位為 pixel；兩邊 mask 尺寸不同也能算。
  - `hausdorff`：A、B 兩組**邊界 pixel** 之間的對稱 Hausdorff 距離，也就是「任一邊的邊界點到另一邊最近邊界點的距離」的最大值。反映形狀與位置整體差多少；只有兩組邊界完全相同時才是 0。
  - `gap`：A、B **前景 pixel** 之間的最近距離，也就是兩物體最窄的間隙。兩物體有重疊（包括一個完全包住另一個）時為 0；左右或上下緊貼、沒有重疊時為 1；斜角相鄰時為 √2。
  - 邊界 pixel 的判定方式見下方「邊角案例」。
- **不重疊面積**（`non_overlap_pixels`）：只在其中一個 mask 為前景的 pixel 數（A XOR B）。兩物體完全不重疊時，數值等於兩者面積相加。
  - 選了這一項時，同時輸出**重疊面積** `overlap_pixels`（兩個 mask 都是前景的 pixel 數，A AND B）。兩者的關係是 `non_overlap = a_pixels + b_pixels − 2 × overlap`。
  - 這兩個值都是逐 pixel 比較，所以要求兩邊 mask 尺寸相同。
- **各物體面積**（`a_pixels`、`b_pixels`）：A、B 物體各自的前景 pixel 數。不屬於任何量法，**永遠輸出**，兩邊 mask 尺寸不同也能算。

### 配對方式

- `all_pairs`：A 的每個物體與 B 的每個物體各比一次。輸出順序為 A 依輸入順序，內層 B 依輸入順序。
- `best_confidence`：兩邊各取信心最高的一個物體，只輸出一筆。先排除空 mask 的物體再選；信心為 NaN 時視為最低；同分時取輸入順序在前者。

## 座標與正負號慣例

- 影像座標：原點在左上角，x 為欄（向右增加），y 為列（**向下增加**）；單位為 pixel。
- pixel 的中心位於整數索引上，例如第 0 欄第 0 列的 pixel 中心為 (0, 0)，不是 (0.5, 0.5)。
- 正負號（**暫定**）：`dx = cx(B) − cx(A)`、`dy = cy(B) − cy(A)`，也就是「從 A 指向 B」。`dx > 0` 表示 B 在 A 右邊，`dy > 0` 表示 B 在 A **下方**。
- `distance = √(dx² + dy²)`，永遠 ≥ 0。

## 邊角案例

| 情況 | 行為 |
|---|---|
| 空 mask（前景 pixel 數為 0，含 0×0 的 mask） | 不算物體，不參與配對，也不參與尺寸檢查。若一邊只剩空 mask，該邊視為沒有物體 → FAILED |
| 物體碰到影像邊緣 | 影像外視為背景，所以貼著影像邊緣的前景 pixel 會算成邊界。物體被畫面切掉時，這條邊界是畫面造成的，不是物體真正的輪廓，`hausdorff` 會受影響（`gap` 用前景，不受影響） |
| mask 中有洞 | 洞視為背景，洞的周圍也算邊界，因此會影響 `hausdorff`。另一個物體若整個位在洞裡，兩者沒有重疊，`gap` 是它到洞邊的距離（≥ 1），不是 0。中心點與面積只計前景 pixel |
| 一個物體由多塊不相連的區域組成 | 仍視為**一個**物體：中心點是所有區域的平均，可能落在物體外面；每一塊的邊界都算進 `hausdorff`，`gap` 取最近的那一塊 |
| 邊界 pixel 的判定 | 前景 pixel 的上下左右（4 鄰域）任一個是背景或在影像外，就是邊界。單一 pixel 或寬度只有 1 的線，整個物體都是邊界 |
| 兩邊 mask 尺寸不同 | node 照常發布：`non_overlap_pixels`、`overlap_pixels` 填 -1，中心點與邊界差距照算（座標以各自影像的左上角為原點）。核心選了不重疊面積時會回報兩邊尺寸的錯誤，見「核心的錯誤」 |
| mono8 資料長度不是 `step × height` | 那個物體被跳過，其餘照樣比較，見「無效的 mask」 |

## 狀態

純 Rust 核心 crate `mask_compare_core`（`core/`）與 ROS 2 外層 ROS 套件／crate `mask_compare_ros`（`ros/`）。執行檔 `mask_compare` 以 `ros2 launch mask_compare_ros mask_compare.launch.xml` 或 `ros2 run mask_compare_ros mask_compare` 啟動；另有健康檢查 `node_ready <node 完整名稱>`：node 初始化完成後寫就緒檔（`$ROS_NODE_READY_DIR`，未設定時為 `/tmp/ros_node_ready`），正常結束時刪除。就緒檔名是 node 完整名稱去掉開頭的 `/`、其餘 `/` 換成 `.`（`/t/mask_compare` → `t.mask_compare`），內容是 `<pid> <starttime>`，PID 被別的行程重用時不算就緒。`node_ready` 回傳 0 表示就緒、1 表示未就緒、2 表示用法錯誤，細節見 [doc/node-spec.md](doc/node-spec.md)「就緒與健康檢查」。

收到第一個 SIGINT 或 SIGTERM 時 node 正常結束並刪除就緒檔；同一種信號收到第二次時走預設動作，可以強制中斷卡住的 node。

核心的 `log` 記錄轉送到 node 的 ROS logger（rosout），等級對應 trace／debug → DEBUG、info → INFO、warn → WARN、error → ERROR。是否印出由 `--ros-args --log-level` 決定，不看 `RUST_LOG`；rosout 記錄的檔案與行號指向轉送模組，不是產生 log 的位置。見 [doc/node-spec.md](doc/node-spec.md)「log」。

基礎設施來自 [ros_node-rs](https://github.com/ycpss91255-lab/ros_node-rs) 範本，映像以它的共用映像 `ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base` 為基底。介面套件在 `interfaces.repos` 以 tag 固定（vision_interfaces v0.1.0、pipeline_scheduler v0.2.0-rc2 的 `pipeline_scheduler_msgs`），建置在映像裡；整合套件 `pipeline_scheduler_step` 是 Cargo 的 git 依賴，tag v0.2.0-rc2。

所有指令都在 Docker 容器內執行，主機只需要 `just` 與 `docker`。`mask_compare_ros` 建置時需要已 source 的 ROS 環境（`ROS_DISTRO`、`AMENT_PREFIX_PATH`），容器內已設定好：

```sh
just e2e     # 建置並啟動實際 ROS 節點，驗證兩個合成情境
just test    # 建 devel-test 映像，跑 test/bats/ 的 unit、repo、image 測試（含 cargo test --workspace）
just lint    # cargo fmt --check 與 clippy（警告視為錯誤）
just build   # 建 devel 映像，在容器裡 cargo build
```

從乾淨的 clone 或 git worktree 直接執行 `just e2e`，無須先跑 `just test`。容器會用 `example/mask_compare.param.yaml` 啟動節點，依 `example/scenario.json` 送出指令與輸入，再逐項列出實際值、`example/expected.json` 的預期值與容差。正常情境會比對兩個中心相距 3 pixel 的 2×2 方塊。略過 reference 時，預期節點回報 FAILED、說明缺少 reference 且不發布結果。兩個情境都符合預期時，最後一行為 `E2E PASS`，結束碼為 0。失敗時印出 `E2E FAIL`，結束碼非 0。

`just test` 的測試容器（compose 的 `test` 服務）使用 private IPC：`setup.toml` 的 `["stage:devel-test"]` 設 `"network.ipc" = "private"`。測試裡的 ROS 節點用 Fast DDS 共享記憶體傳輸，在 host IPC 下會把 `fastrtps_*` 檔寫進主機 `/dev/shm`，節點異常結束就留下並累積，也會經共享記憶體和主機或其他容器的 DDS 參與者互通。private IPC 讓這些檔案留在容器自己的 `/dev/shm`，容器移除時一起清掉，容器內節點之間仍走共享記憶體。`/dev/shm` 大小是 Docker 預設 64 MB，可用 `[resources] shm_size` 調整（只對非 host IPC 的服務生效）。devel 服務（`just docker run`）維持 `[network]` 的 `ipc = "host"`，執行期預設不變。

每對物體的邊界差距計算耗時為 O(N₁ + N₂ + B₁ × B₂)，其中 N₁、N₂ 是兩張 mask 各自的總像素數，B₁、B₂ 是各自的邊界點數。兩張 mask 有共同前景像素時，`gap` 為 0，否則只比較邊界點來求最短距離。`hausdorff` 仍會比較兩邊的邊界點。鋸齒狀或棋盤狀 mask 的邊界點很多，兩邊點數相近時仍是 O(邊界點數²)。

## 執行映像

`runtime` 以 `ros:humble-ros-core` 為底，只帶入 release 建置的節點、介面套件、執行相依套件與啟動腳本。容器啟動時會載入 ROS、`/opt/interfaces/install` 與 `/opt/app/install` 的環境。

```sh
docker run --rm <image> ros2 launch mask_compare_ros mask_compare.launch.xml
```

`RUNTIME_IMAGE` 與 `BASE_IMAGE` 必須使用相同的 ROS 版本。升級時請同步更新 `setup.toml` 的 `[[build.args]]` 和 `.github/workflows/main.yaml` 的 `build_args`。

CI 會在 `runtime` 上建置 `runtime-test`，以 `ros2 run` 與 `ros2 launch` 分別啟動節點並確認就緒。任一測試失敗都會讓建置失敗。

`runtime-test` 依 `ros-env` 編入的套件清單逐一檢查 `lib<pkg>__rosidl_typesupport_c.so`。`vision_interfaces` 和 `pipeline_scheduler_msgs` 從原始碼建置，隨 `/opt/interfaces/install` 帶入。若新增的介面套件由 apt 提供且基底映像未包含，請在 `runtime` 的 `apt-get install` 補上對應套件。

`runtime-test` 依檔頭辨識 `/opt/app/install` 內 `lib/mask_compare_ros/` 下的 ELF 執行檔，略過腳本，逐一執行 `ldd`。若缺少函式庫或符號版本，測試會列出受影響的執行檔與缺少項目。找不到任何 ELF 執行檔也會讓建置失敗。

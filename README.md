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
- 用一份 TOML 宣告自己的輸入與輸出，資料型別引用 [vision_interfaces](https://github.com/ycpss91255-lab/vision_interfaces)（D32、D35）。

## 輸入與輸出

| 方向 | 型別（vision_interfaces） | 說明 |
|---|---|---|
| 輸入 | `SegmentationResult` ×2 | `prompt_name` 分別是範例 A 與 B，以 `request_id` 配對 |
| 輸出 | `MaskComparisonArray` | 每個請求一則，內含每一對物體的 `MaskComparison` |

- topic 為 `~/input/<port>`、`~/output/<port>`，port 名稱與 `module.toml` 一致（待 ROS 外層實作時定案）。
- 每個物體的 mask 是 mono8，**任何非 0 值都算前景**（vision_interfaces 規定為 0／255）。
- 失敗不放在輸出訊息裡，由排程器的步驟狀態回報（FAILED 與原因，見下方「失敗」）。

### 核心結果與訊息欄位的對應

訊息格式依 [vision_interfaces#1](https://github.com/ycpss91255-lab/vision_interfaces/issues/1) 的約定。每一筆核心 `Comparison` 對應一個 `MaskComparison`，依輸出順序放進 `MaskComparisonArray`。

| 核心欄位 | `MaskComparison` 欄位 | 說明 |
|---|---|---|
| A 邊的 `MaskSet.label`、`a_id` | `prompt_name_a`、`instance_id_a` | 這一對中 A 物體是誰 |
| B 邊的 `MaskSet.label`、`b_id` | `prompt_name_b`、`instance_id_b` | 這一對中 B 物體是誰 |
| `centroid.a`、`centroid.b` | `centroid_a`、`centroid_b` | `geometry_msgs/Point`，x、y 為 pixel 座標，z 固定為 0 |
| `boundary.hausdorff`、`boundary.gap` | `boundary_hausdorff`、`boundary_gap` | pixel |
| `centroid` 的 `dx`、`dy`、`distance`，`non_overlap_pixels`、`overlap_pixels`、`a_pixels`、`b_pixels` | 見 vision_interfaces 的 `MaskComparison` 文件 | |

沒計算的值（量法沒選）：浮點欄位填 NaN，整數欄位填 -1（整數欄位為 int64，所以能放 -1）。`a_pixels`、`b_pixels` 永遠有值。

### 失敗（FAILED）

依下列順序檢查，遇到第一個錯誤就停止：

1. **沒有選任何量法**：設定錯誤。
2. **某一邊沒有物體**：回報 FAILED，說明是哪一邊（A、B 或兩邊）以及該邊的 `prompt_name`；兩邊都沒有時兩個都列出，A 在前。前景 pixel 數為 0 的物體不算物體。訊息例：`no object on side A (label "cup")`、`no object on both sides (label "cup", "bottle")`。
3. **兩邊 mask 尺寸不同**（**只在選了不重疊面積時檢查**）：A 的每個物體都和 B 的每個物體比較尺寸，與配對方式無關（`best_confidence` 沒選到的物體也算）；回報第一組不同的兩邊寬、高。訊息例：`mask size mismatch: A is 64x80, B is 8x8 (width x height)`。

## 參數與預設值

預設值只寫在 `config/<node>.param.yaml`，並以 schema 驗證；程式內不寫預設值（D46、D50）。行為上的選擇都可以調整，**預設輸出所有能提供的資料**（D35、D38）。參數檔的確切鍵名待外層實作時定案，下表欄位對應核心的 `CompareConfig`。

| 參數 | 意義 | 可選值 | 預設 |
|---|---|---|---|
| `metrics.centroid` | 中心點差距 | true／false | true |
| `metrics.boundary` | 邊界差距（`hausdorff` 與 `gap` 一起算） | true／false | true |
| `metrics.non_overlap` | 不重疊面積 | true／false | true |
| `pairing` | 任一邊有多個物體時的配對方式 | `all_pairs`、`best_confidence` | `all_pairs` |

三種量法至少要選一種，全部關閉會被視為設定錯誤。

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
| 兩邊 mask 尺寸不同 | 選了不重疊面積 → FAILED，回報兩邊尺寸；沒選 → 正常輸出（中心點與邊界差距都可跨尺寸比較，座標以各自影像的左上角為原點） |
| mono8 資料長度不是寬×高 | 無法建立 mask，回報預期與實際的位元組數 |

## 狀態

開發中：純 Rust 核心 crate `mask_compare_core`（`core/`）與 ROS 2 外層 ROS 套件／crate `mask_compare_ros`（`ros/`：執行檔 `mask_compare` 已建立訂閱 `input/target`、`input/reference` 與發布 `output/result`，比對邏輯尚未接上；另有健康檢查 `node_ready`）。基礎設施來自 [ros_node-rs](https://github.com/ycpss91255-lab/ros_node-rs) 範本，映像以它的共用映像 `ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base` 為基底。

所有指令都在 Docker 容器內執行，主機只需要 `just` 與 `docker`：

```sh
just test    # 建 devel-test 映像，跑 test/bats/ 的 unit、repo、image 測試（含 cargo test --workspace）
just lint    # cargo fmt --check 與 clippy（警告視為錯誤）
just build   # 建 devel 映像，在容器裡 cargo build
```

目前的邊界差距用暴力法計算（每一對物體為 O(|A|×|B|)），大型 mask 搭配 `all_pairs` 時可能較慢；之後可以換成距離轉換，不影響輸出。

# mask_compare

vision 系統的**應用層**：比對兩個分割 mask，在 2D 影像上相差多少 pixel。架構決策見 [vision_system#1](https://github.com/ycpss91255-lab/vision_system/issues/1)（D39、D40、D41）。

## 情境

| 情境 | 說明 | 狀態 |
|---|---|---|
| 同一張影像裡的兩個不同物體 | 例如零件與它該放的位置，量兩者相差多少 pixel | 第一版 |
| 同一個物體在兩張影像中 | 例如參考圖與目前畫面，量物體偏移多少 pixel | 之後再做 |

## 量法

由 config 選擇，**預設全部輸出**（D35、D38）：

- 中心點差距（dx、dy、距離）
- 邊界差距
- 不重疊的面積（pixel 數）

## 在系統中的位置

- 輸入：兩個 mask，來自分割後端（例如 seggpt）。請求帶兩組範例，由 [pipeline_scheduler](https://github.com/ycpss91255-lab/pipeline_scheduler) 各跑一次分割，兩個結果都到齊後送進來（D40）。
- 只處理 2D pixel。3D 位置的比對在 [pose_compare](https://github.com/ycpss91255-lab/pose_compare)（D41）。
- 用 Rust 寫（D31）。核心不綁 ROS，ROS 2 只作為最外層的通訊方式（D9）。
- 用一份 TOML 宣告自己的輸入與輸出，資料型別引用 [vision_interfaces](https://github.com/ycpss91255-lab/vision_interfaces)（D32、D35）。

## 狀態

佔位中，尚未實作。

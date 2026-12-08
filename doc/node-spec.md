# Rust ROS 2 node 規範

> 規格：ycpss91255-lab/ros_node-rs#2｜架構決策：ycpss91255-lab/vision_system#1（D9、D10、D23、D28、D46、D49、D50）

## 目的

讓不同人（或不同 agent）寫的 Rust ROS 2 node 有一致的外部行為：命名、namespace、參數、QoS、log、錯誤處理、生命週期、健康檢查與目錄結構。範本（ros_node-rs#1）照本規範實作，並以測試檢查本規範中可自動檢查的項目。

## 適用範圍

- 任何以 Rust（rclrs）撰寫的 ROS 2 node，**不限 vision**，也不限被 pipeline_scheduler 指揮的 node（D50）。
- 被排程器指揮所需的部分（`StepCommand`、`StepStatus`、接線公告）不在本文件，見「範圍外」。
- 第三方 ROS 套件不在範圍內（D10）。
- 第一版只支援 ROS 2 Humble＋rclrs 0.8.0（Rust 1.85），對齊 D43 與 ros_node-rs 的映像（#2 決定 Q11）。
- 本規範放在 `ros_node-rs/doc/node-spec.md`：D49 原寫放在 `rust_ros2_template`，D50 已將它改名為 `ros_node-rs`（#2 決定 Q12）。

**原則：以現成規範為基礎，只寫我們不同或補充的地方。** 下文沒寫到的事項，一律照「採用的外部規範」。

## 採用的外部規範

- Autoware ROS node 規範（各子頁如下；總覽頁 `.../ros-nodes/` 於 2026-12-08 回 404，舊網域會 301 轉到 `docs.autoware.org`）：
  - [topic-namespaces](https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/topic-namespaces/)
  - [parameters](https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/parameters/)
  - [console-logging](https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/console-logging/)
  - [message-guidelines](https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/message-guidelines/)
  - [directory-structure](https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/directory-structure/)
  - [launch-files](https://autowarefoundation.github.io/autoware-documentation/main/contributing/coding-guidelines/ros-nodes/launch-files/)
- ROS 2 topic 與 service 命名：https://design.ros2.org/articles/topic_and_service_names.html
- REP 144（套件命名）：https://ros.org/reps/rep-0144.html
- REP 103（單位與座標慣例）：https://ros.org/reps/rep-0103.html
- REP 105（mobile platform 座標系）：https://ros.org/reps/rep-0105.html
- REP 2003（感測器資料與 map 的 QoS）：https://ros.org/reps/rep-2003.html
- REP 2004（套件品質等級）：https://ros.org/reps/rep-2004.html

message 的定義與欄位規則照 Autoware message-guidelines；使用者介面的 `.msg`／`.srv` 放在 `vision_interfaces`（D23），不在本規範範圍。launch 檔照 Autoware launch-files。

本文範例的模組一律以 `seggpt_rs`、namespace `/vision` 示意。

## topic 命名

規定：

- node 必須支援 namespace，**不得發布到全域 topic**（不得用 `/` 開頭的絕對名稱寫死在程式裡）。
- node 之間的資料 topic 用 private 名稱：輸入 `~/input/<port>`、輸出 `~/output/<port>`；除錯與視覺化用 `~/debug/...`。
- `<port>` 用 snake_case，照 ROS 2 topic 命名規則。

**我們不同的地方**：Autoware 的 `~/input`、`~/output` 是寫在程式內的名稱慣例；我們把它當成參數 `topics.input.<port>`、`topics.output.<port>` 的預設值，寫在 repo 的參數檔（不寫在程式內），實際名稱可依「topic 名稱覆蓋」一節的分層覆蓋（D46、D50）。其他照搬 Autoware topic-namespaces 與 ROS 2 topic 命名。

範例（node `seggpt_rs` 跑在 namespace `/vision`）：

| 程式內名稱 | 展開後 |
|---|---|
| `~/input/frame` | `/vision/seggpt_rs/input/frame` |
| `~/output/mask` | `/vision/seggpt_rs/output/mask` |
| `~/debug/overlay` | `/vision/seggpt_rs/debug/overlay` |

來源：Autoware topic-namespaces、ROS 2 topic 與 service 命名。

## topic 名稱覆蓋

規定：每個 port 的實際 topic 由參數 `topics.input.<port>`、`topics.output.<port>` 決定，依下列三層合併，**後面的蓋過前面的**，每一層都要有測試（ros_node-rs#2 驗收關卡）。#2 表格原本的第 1 層（自動展開的預設名稱）與第 2 層（參數檔）合為一層：預設值也寫在參數檔，程式內不寫任何預設值（D50 第 4 點；#2 決定 Q1）。

1. 參數檔：repo 的預設參數檔 `config/<node>.param.yaml` 寫入預設值 `~/input/<port>`、`~/output/<port>`，展開例：`~/input/frame` → `/vision/seggpt_rs/input/frame`。
   ```yaml
   /**:
     ros__parameters:
       topics:
         input:
           frame: ~/input/frame
   ```
   部署用參數檔再覆蓋 `topics.input.<port>`、`topics.output.<port>`（repo 預設參數檔 < 部署用參數檔，見「參數分層」）：
   ```yaml
   /**:
     ros__parameters:
       topics:
         input:
           frame: /cam1/image
   ```
2. 啟動時：ROS param 或 ROS 原生 remap。
   - ROS param：`ros2 run seggpt_rs seggpt_rs --ros-args -p topics.input.frame:=/cam2/image -r __ns:=/vision`
   - remap：`ros2 run seggpt_rs seggpt_rs --ros-args -r __ns:=/vision -r ~/input/frame:=/cam2/image`
3. 排程器的**接線公告**（可選）：執行中切換 topic、不用重啟 node。本規範**只定義掛點**：ROS 外層在合併完第 1–2 層後，保留一個「外部來源可在執行中改寫 port → topic 對應並重建 publisher／subscriber」的介面。接線公告的訊息格式、行為，以及關閉這一層用的參數，都由 pipeline_scheduler 的可選套件定義（D50；#2 決定 Q3），不在本規範範圍。

`-p` 與 `-r` 的關係（#2 決定 Q2）：

- `-p` 與 `-r` 同時給時，`-p` 優先：外層用參數解析出來的名稱建立 publisher／subscriber，不另做合併邏輯。
- remap 只在參數維持預設值 `~/input/<port>`（或 `~/output/<port>`）時生效：此時外層傳給 rcl 的名稱就是 `~/input/<port>`，`-r ~/input/<port>:=...` 才比對得到；參數一旦被參數檔或 `-p` 改掉，remap 規則就不會命中。

例子（namespace `/vision`，repo 預設參數檔的 `topics.input.frame` 為 `~/input/frame`）：

| 啟動參數 | 實際 topic |
|---|---|
| （都不給） | `/vision/seggpt_rs/input/frame` |
| `-p topics.input.frame:=/a` | `/a` |
| `-r ~/input/frame:=/b` | `/b`（參數維持預設，remap 生效） |
| `-p topics.input.frame:=/a -r ~/input/frame:=/b` | `/a`（`-p` 優先） |
| 部署參數檔設 `/cam1/image`，再給 `-r ~/input/frame:=/b` | `/cam1/image`（參數已非預設，remap 不命中） |

以上兩條規則各有一個測試：兩者同時給時以 `-p` 為準；只給 `-r` 時 remap 生效。

**我們不同的地方**：Autoware 與 ROS 2 只有 remap 一種覆蓋方式，名稱寫在程式內；我們把 topic 名稱當成參數，預設值寫在參數檔，以參數分層為主要覆蓋方式，remap 只是 ROS 原生的輔助手段（`-p` 優先），另加（可選的）排程器接線公告掛點。合併邏輯寫在 ROS 外層，核心只拿到合併後的 topic 名稱（D9、D46、D50）。

來源：D46、D50；#2 決定 Q1、Q2、Q3。

## node 名稱

規定：

- node 名稱等於模組名稱，snake_case（ROS 名稱不允許 `-`；例：repo `seggpt-rs` 的 node 名稱為 `seggpt_rs`）。
- 同一模組跑多份時，以 namespace 區分，不改 node 名稱：
  ```sh
  ros2 run seggpt_rs seggpt_rs --ros-args -r __ns:=/vision/left
  ros2 run seggpt_rs seggpt_rs --ros-args -r __ns:=/vision/right
  ```
- 套件名稱照 REP 144。

**我們不同的地方**：無，照搬 Autoware 與 ROS 2 命名；只補充「多份以 namespace 區分、不改 node 名」這條使用方式。

來源：Autoware、ROS 2 topic 與 service 命名、REP 144。

## 參數

規定：

- 預設值**只**放在 repo 內的 `config/<node>.param.yaml`。
- 程式只**宣告**參數、**不給預設值**；參數檔缺值時 node 啟動失敗並以 log 說明缺哪個參數。
- 參數檔頂層使用 `/**:` 加 `ros__parameters`，讓 node 被 remap 或改 namespace 後仍適用。
- 每個參數檔附 JSON Schema：`schema/<node>.schema.json`，CI 驗證參數檔能通過 schema（驗收關卡）。
- 參數名稱用 snake_case，以 `.` 分組（例：`topics.input.frame`）。
- topic 名稱也是參數：repo 的預設參數檔要寫 `topics.input.<port>: ~/input/<port>`、`topics.output.<port>: ~/output/<port>`，沒有例外（見「topic 名稱覆蓋」）。
- 禁止用 `.discriminate(|_| Some(<常數>))` 這類寫法在程式內塞入初始值：效果等同在程式內寫預設值（#2 決定 Q5）。

**我們不同的地方**：Autoware parameters 已要求 param.yaml + schema、不在程式內寫預設值；我們照搬，並補充：(1) 參數檔路徑固定為 `config/<node>.param.yaml`、schema 固定為 `schema/<node>.schema.json`；(2) topic 名稱的預設值也只放參數檔；(3) 明文禁止以 `.discriminate` 塞常數；(4) 「程式內沒有以預設值宣告參數」由 CI 的 `gate` 以 `script/lint/param_no_default.sh` 檢查。

lint 的已知限制：`script/lint/param_no_default.sh` 只檢查 `.default(`、`.default_from_iter(`、`.default_string_array(` 三種呼叫，**不檢查 `.discriminate`**；這條禁止目前靠 review 把關。

範例 `config/seggpt_rs.param.yaml`：

```yaml
/**:
  ros__parameters:
    topics:
      input:
        frame: ~/input/frame
      output:
        mask: ~/output/mask
    score_threshold: 0.5
```

範例 `schema/seggpt_rs.schema.json`（Autoware 格式）：

```json
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "title": "Parameters for seggpt_rs",
  "type": "object",
  "definitions": {
    "seggpt_rs": {
      "type": "object",
      "properties": {
        "score_threshold": { "type": "number", "minimum": 0.0, "maximum": 1.0 }
      },
      "required": ["score_threshold"]
    }
  },
  "properties": {
    "/**": {
      "type": "object",
      "properties": {
        "ros__parameters": { "$ref": "#/definitions/seggpt_rs" }
      },
      "required": ["ros__parameters"]
    }
  },
  "required": ["/**"],
  "additionalProperties": false
}
```

頂層的 `"additionalProperties": false` 讓 schema 本身拒絕 `/**` 以外的頂層 key（例如寫死 node 名稱的 `seggpt_rs:`），不靠工具另外檢查。

驗證指令（在 devel-test 映像內執行；CI 的 `gate` 也跑這個）：`script/lint/param_schema.sh --repo .`，會以 `schema/<node>.schema.json` 檢查每個 `config/<node>.param.yaml`，缺 schema 也算失敗。

Rust 片段（示意；rclrs 的確切 API 以範本 #1 實作時所用版本為準）：

```rust
// 只宣告、不給預設值：參數檔缺值時宣告失敗，node 以錯誤結束啟動
let score_threshold = node
    .declare_parameter::<f64>("score_threshold")
    .mandatory()?;
```

來源：Autoware parameters、D50。

## 參數分層

規定：同一參數依下列順序合併，後面的蓋過前面的：

1. repo 內的預設參數檔 `config/<node>.param.yaml`
2. 部署用的參數檔（由部署端提供）
3. 啟動時指定的 ROS param（`-p`）
4. （僅適用 topic 名稱）排程器接線公告，見「topic 名稱覆蓋」

合併在 ROS 外層完成，核心只拿到合併後的設定（D9）。

```sh
ros2 run seggpt_rs seggpt_rs --ros-args \
  --params-file config/seggpt_rs.param.yaml \
  --params-file /deploy/seggpt_rs.param.yaml \
  -p score_threshold:=0.7
```

`-p` 的優先順序由 ROS 外層（`node_ros::params`）保證：外層從命令列取出所有 `-p`，原樣再以 node 專屬參數（rclrs `NodeOptions::arguments`）套用一次，因此 `-p` 一定蓋過兩層參數檔，不論它在命令列上的位置。只靠 rcl 做不到這點：rcl 依 node 名稱合併參數時，參數檔裡指名 node 的區塊（例如 `/vision/seggpt_rs:`）會蓋過 `-p`（`-p` 存在 `/**` 底下），即使 `-p` 寫在最後。兩層參數檔之間仍依命令列順序：repo 預設檔 → 部署檔。另：參數檔中指名 node 的區塊與 `/**` 區塊之間，rclrs 0.8 以指名 node 的區塊為準。

Rust node（rclrs 0.8）**不支援**帶 node 名稱前綴的 `-p`（`-p <node>:<name>:=<value>`）：rclrs 只套用存在 `/**` 或 node 完整名稱底下的參數，前綴寫 node 名稱時會被**默默忽略**；rcl 又不接受前綴裡有 `/`（寫完整名稱會在啟動時失敗）。要指定單一 node 的參數，改用不帶前綴的 `-p`，或部署用參數檔。

**我們不同的地方**：Autoware 只有單一 param.yaml；我們固定為「repo 預設 < 部署 < 啟動 param」三層，並規定核心不得自己讀參數檔或 ROS param，只收合併後的設定結構（D9、D50）。`module.toml` 與排程器的 `config.toml` 不是 ROS param，維持 TOML，不在此分層內（D50）。

來源：D9、D46、D50。

## QoS

規定：

- 每個 publisher／subscriber **明確設定 QoS**，不依賴 rclrs 或 RMW 的預設值。
- 感測器資料（影像、點雲等）依 REP 2003：感測器驅動以 `SystemDefaultsQoS` 發布；直接消費感測器資料的 subscriber 用 `SensorDataQoS`（best effort）。
- 處理階段之間（例如 `~/output/mask` 到下游 node）預設 reliable、volatile、keep last；depth 由參數檔給（#2 決定 Q4）。
- 每個 port 的 QoS 可由參數覆蓋，參數名稱為 `qos.<input|output>.<port>.{reliability,durability,history,depth}`（#2 決定 Q4）；預設值與其他參數一樣寫在 repo 的參數檔：
  ```yaml
  /**:
    ros__parameters:
      qos:
        input:
          frame:            # 直接消費感測器資料
            reliability: best_effort
            durability: volatile
            history: keep_last
            depth: 1
        output:
          mask:             # 處理階段之間
            reliability: reliable
            durability: volatile
            history: keep_last
            depth: 10
  ```

**我們不同的地方**：REP 2003 只規範感測器資料與 map 的 QoS；我們補充：(1) 所有 endpoint 都要明確寫 QoS；(2) 處理階段之間的預設 QoS；(3) QoS 可由參數 `qos.<input|output>.<port>.*` 覆蓋。

Rust 片段（示意）：

```rust
let sub = node.create_subscription::<sensor_msgs::msg::Image, _>(
    frame_topic.as_str().qos(rclrs::QOS_PROFILE_SENSOR_DATA),
    move |msg: sensor_msgs::msg::Image| { /* ... */ },
)?;
```

來源：REP 2003。

## 單位與座標

規定：單位用 SI（REP 103），座標系與 frame 命名依 REP 105。相機在機器人上的外參由機器人的 tf 負責（D28），node 不自行寫死外參。

**我們不同的地方**：無，照搬 REP 103、REP 105。

範例：距離用 m、角度用 rad、時間用 s；影像光學座標系用 `*_optical_frame`（z 向前、x 向右、y 向下）。

來源：REP 103、REP 105。

## log

規定：

- 等級用法依 Autoware console-logging（DEBUG／INFO／WARN／ERROR／FATAL 的使用時機）。
- 重複出現的訊息要限流（throttle）或只記一次（once），避免洗版。
- **核心 crate 不依賴 ROS 的 logging**，改用 Rust 的 `log` 或 `tracing`；由 ROS 外層轉接到 ROS logging（rosout）。

**我們不同的地方**：Autoware 假設 node 直接用 rclcpp 的 logging macro；我們把核心與外層分開，核心只用 `log`／`tracing`，外層負責轉接（D9）。

Rust 片段（核心，示意）：

```rust
// core crate：不依賴 rclrs
tracing::warn!(port = "frame", "input frame dropped: decode failed");
```

外層把 `tracing` 事件轉成 ROS log（等級對應：trace/debug→DEBUG、info→INFO、warn→WARN、error→ERROR）。外層轉送時依呼叫位置（record 的 file＋line）限流：同一個位置每秒最多轉送一筆，所有等級都適用（`node_ros::logging::Throttle`），所以核心不必自己限流。

來源：Autoware console-logging、D9。

## 錯誤處理

規定：

- 單筆資料處理失敗**不得讓 node 結束**（不得 `panic!`／`unwrap` 在資料路徑上、不得 `std::process::exit`）。
- 失敗時以 log 說明原因（含 port、原因），重複錯誤依「log」一節限流。第一版只用 log，不規定其他狀態回報機制（#2 決定 Q7）。
- 被排程器指揮時的狀態回報由 pipeline_scheduler 的 `StepStatus` 負責，不在本規範範圍（D50）。
- 啟動階段失敗（參數缺漏、schema 不符、無法建立 endpoint）時，以 log 說明原因，並以**非 0 結束碼**結束（#2 決定 Q8）。

**我們不同的地方**：此項沒有對應的外部規範，為我們補充。

範例：

```rust
match core.process(frame) {
    Ok(mask) => publisher.publish(to_msg(mask))?,
    Err(e) => log_warn!(node.logger().throttle(Duration::from_secs(1)), "process failed: {e}"),
}
```

（示意；限流 API 以範本採用的 rclrs 版本為準。）

來源：無（我們補充）。

## 生命週期

規定：第一版用**一般 node**（非 lifecycle node）；初始化（參數宣告與驗證、endpoint 建立、核心初始化）全部完成後才回報就緒（見「就緒與健康檢查」）。日後 rclrs 原生支援 lifecycle node 時再改。

**我們不同的地方**：ROS 2 提供 managed（lifecycle）node；我們因 rclrs 尚未原生支援而暫不採用。

確認方式與結果（確認日期 2026-12-08）：

- crates.io 上 `rclrs` 最新版本為 0.8.0（GitHub release `v0.8.0`，2026-09-23）。
- 在 `ros2-rust/ros2_rust` 的 `main` 分支原始碼樹中搜尋路徑含 `lifecycle` 的檔案：無。
- 上游 issue ros2-rust/ros2_rust#296「Implement lifecycle nodes」（2022-11-29 開立）於確認日仍為 open。
- 註記：第三方 crate `rosrustext_rosrs` 宣稱在 rclrs 上提供 lifecycle（`LifecycleNode::create`）與參數功能（規格寫「以 Jazzy 為主」）。本規範只註記它的存在，不驗證、不採用（#2 決定 Q13）。
- GitHub release `v0.8.0` 的 release note 全文未提及 lifecycle（新增項目為 Lyrical 支援、參數 callback、re-export 訊息等）。

重新確認時，照上列步驟（crates.io 版本、原始碼樹、#296 狀態）重做並更新本節日期。

來源：無（我們補充）；ros2-rust/ros2_rust#296。

## 就緒與健康檢查

規定（ros_node-rs#1 Q6 決定：node 自己回報就緒，檢查指令只讀本機狀態）：

- 「就緒」＝「生命週期」一節的初始化全部完成（參數宣告與驗證、endpoint 建立、核心初始化）。
- **就緒檔**：node 啟動時，`node_ros::ready` 先刪掉這個 node 舊的就緒檔（容器重啟後留下的檔案不算就緒）；初始化全部完成後寫入就緒檔，內容是 node 的 PID 加一個空白再加行程的 starttime（`/proc/<pid>/stat` 的第 22 欄，例：`1234 567890`），PID 被別的行程重用時不會被誤判為就緒；node 正常結束（含收到 SIGINT／SIGTERM）時刪除就緒檔。
- 就緒檔路徑：`<目錄>/<檔名>`。
  - 目錄：環境變數 `ROS_NODE_READY_DIR`，未設定（或為空）時用 `/tmp/ros_node_ready`。這是執行期的約定，不是 ROS 參數，所以不違反「程式內不寫參數預設值」（D50）。
  - 檔名：node 完整名稱去掉開頭的 `/`，其餘 `/` 換成 `.`。例：`/vision/seggpt_rs` → `vision.seggpt_rs`。
- **檢查指令** `node_ready <node 完整名稱>`（`node_ros` 的 bin，安裝在 `lib/node_ros/`，也可用 `ros2 run node_ros node_ready <node>`）：就緒檔存在、裡面的 PID 還活著、而且該行程的 starttime 與檔案相符，回傳 0；否則回傳 1（只有 PID 的舊格式一律當成未就緒）；用法錯誤（`-h`／`--help`、沒給參數、多個參數、空名稱或只有 `/`）回傳 2 並印出用法。
- node 被 SIGKILL 時就緒檔會留下，但 PID 已不存在，`node_ready` 仍回傳非 0。
- 此指令供 base 的 Docker healthcheck 使用，對齊 ycpss91255-lab/base#1627（TOML 支援 `healthcheck` 與 `depends_on: condition: service_healthy`）與其子項 ycpss91255-lab/base#1940（每個 service 可選的 `healthcheck` 表：`test`、`interval`、`timeout`、`retries`、`start_period`）。兩者於 2026-12-08 仍為 open；之後欄位若改變，只影響下面的 TOML 範例，不影響指令的形式。

理由：不依賴 DDS discovery（用 `ros2 node list`／`node info` 檢查每次要 1～3 秒，容易超過 healthcheck 的 `timeout`，結果也受網路設定影響）；「初始化全部完成」只有 node 自己知道。

**我們不同的地方**：此項沒有對應的外部規範，為我們補充。

範例：

```toml
# base 的 TOML（依 base#1940 的欄位）
[services.seggpt_rs.healthcheck]
test = ["CMD", "bash", "-c", "source /opt/ros/humble/setup.bash && <install>/lib/node_ros/node_ready /vision/seggpt_rs"]
interval = "5s"
timeout = "2s"
retries = 3
start_period = "30s"
```

`node_ready` 執行時需要 ROS 的 shared library（`librcl.so` 等），而 exec 形式（`CMD`）的 healthcheck 不會經過容器的 entrypoint，不會載入 ROS 環境，所以要先 source `/opt/ros/humble/setup.bash`；直接執行 `node_ready` 會因找不到函式庫而失敗（結束碼 127），容器會一直被判為不健康。`<install>` 換成容器裡 colcon install 目錄下的 `node_ros`。

Rust 片段（範例 node `ros/src/main.rs` 的用法）：

```rust
let mut readiness = node_ros::ready::Readiness::begin(&node)?; // 刪掉舊檔
// ... 宣告參數、建立 endpoint、初始化核心 ...
node_ros::shutdown::halt_on_signals(executor.commands().clone())?; // SIGINT/SIGTERM 讓 spin 結束
readiness.ready()?;                                             // 寫入 PID 與 starttime
executor.spin(SpinOptions::default()).first_error()?;
readiness.finish()?;                                            // 正常結束時刪檔
```

來源：ros_node-rs#1 Q6 決定；對齊 base#1627、base#1940。

## 核心與外層

規定：

- `core` crate **不得依賴 rclrs 或任何 ROS 套件**（含 `*_msgs`、`rosidl_*`），CI 的 `gate` 檢查（驗收關卡）。
- `ros` crate 是唯一依賴 rclrs 的 crate，職責（#2 決定 Q9）：
  - 參數宣告與分層合併
  - topic 名稱解析（含 `-p`／`-r` 規則與接線公告掛點）
  - QoS 設定與參數覆蓋
  - ROS message 與核心型別的轉換
  - log 轉接（`log`／`tracing` → ROS logging）
  - 就緒回報
- 核心用自己的資料型別；ROS message 與核心型別的轉換寫在 `ros` crate。

**我們不同的地方**：Autoware 沒有強制核心與 ROS 分離；我們依 D9 強制分離，並把所有 ROS 相關職責集中在 `ros` crate。

範例（CI 檢查示意）：

```sh
cargo tree -p <node>_core -e normal --prefix none | grep -E '^(rclrs|rosidl|.*_msgs) ' && exit 1 || exit 0
```

來源：D9。

## 目錄結構

規定：參考 Autoware directory-structure，調整為 Cargo workspace：

```text
<repo>/
├── Cargo.toml            # workspace
├── core/                 # 純 Rust 核心，不依賴 ROS
│   ├── Cargo.toml
│   └── src/
├── ros/                  # ROS 外層（rclrs）
│   ├── Cargo.toml
│   ├── package.xml       # ROS 套件 node_ros（ament_cargo）
│   └── src/
├── config/<node>.param.yaml
├── schema/<node>.schema.json
├── launch/<node>.launch.xml
├── doc/
└── test/
```

`config/<node>.param.yaml` 和 base 的 `config/` 共用同一個目錄：base 的 Dockerfile 會把 `<repo>/config/` 疊加複製到映像的 `/tmp/config/`（template#254），部署時只把 `config/` 的子目錄當成 base 的 component。因此參數檔放在 `config/` 最上層，不能放進子目錄（子目錄是 base 的 component）。

安裝到 ROS 套件時不能整個複製 `config/`（會連 base 的 component 一起裝進去），所以只安裝 `ros/share/config/` 底下的 symlink，每個參數檔一個，cargo ament-build 安裝時會跟著 symlink 複製實際檔案到 `share/node_ros/config/`。**新增參數檔時，要在 `ros/share/config/` 補一個同名的 symlink**，例如 `ln -s ../../../config/<node>.param.yaml ros/share/config/<node>.param.yaml`；少了 symlink 的參數檔不會被安裝，測試會因此失敗。

**我們不同的地方**：Autoware 是單一 C++ 套件（`include/`、`src/`、`CMakeLists.txt`、`package.xml`）；我們改為 `core`、`ros` 兩個 crate 的 Cargo workspace，`config/`、`schema/`、`launch/` 放在 repo 根目錄。`package.xml`（ROS 2 build 需要）放在 `ros/`，ROS 套件名稱為 `node_ros`，`ros` crate 就是這個 ROS 套件（範本 #1 決定）。launch 檔用 `launch/<node>.launch.xml`，與 Autoware 相同（#2 決定 Q10）。

來源：Autoware directory-structure。

## 範圍外

- `StepCommand`、`StepStatus` 與接線公告不在本規範範圍，由 ycpss91255-lab/pipeline_scheduler 的可選套件提供（D50）；本規範只在「topic 名稱覆蓋」保留第 4 層的掛點。
- 範本本身的實作（ros_node-rs#1）。
- 第三方 ROS 套件（D10）。

## 待確認

目前沒有待決項目：#2 的 Q1～Q13 都已決定（Q6 由 ros_node-rs#1 決定），寫入各章節。

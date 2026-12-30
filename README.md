# FakeFish

[![CI](https://github.com/esrrhs/fakefish/actions/workflows/ci.yml/badge.svg)](https://github.com/esrrhs/fakefish/actions/workflows/ci.yml)

用于验证 [esrrhs/fakelua](https://github.com/esrrhs/fakelua) 能力的 **demo 游戏**：在真实可玩场景里串起 FakeLua 的脚本运行时、`runtime.tick` 事件泵、WebSocket、HTTP、MySQL、JSON、定时器与配置解析等能力。

玩法是简易网页 2D PVP：**金币球 · 大鱼吃小鱼**。服务端为单线程 FakeLua 程序，全部玩法逻辑在后端；前端只做表现与输入上报。账号数据存 MySQL，客户端通过 WebSocket 与服务器通信。

> 本仓库是演示与能力验证项目，不是面向上线运营的完整游戏产品。

---

## 设计文档

### 1. 一句话玩法

打开网页即以游客身份进场（无需注册），控制一个「金币球」在共享 2D 场地里移动。金币越多球越大；碰撞时大球吃掉小球，吞掉对方当前金币。

**一局制**：一局内安全区从覆盖全图连续收缩到 0，被吃光或被毒圈扣光金币即**出局**（不再原地复活），最后活下来的玩家**吃鸡**；结算展示数秒后自动开下一局，全员以初始金币重新进场。历史战绩按账号累计（`best_gold`），不因新局清零。

### 2. 目标与非目标

| 目标 | 非目标（本期不做） |
|------|-------------------|
| 用可玩 demo 验证 FakeLua 端到端能力 | 商业化运营、完整内容生态 |
| 可登录/注册的轻量 PVP 沙盒 | 运营级赛季排行、公会、商城、皮肤 |
| 权威服务端：移动、碰撞、吃球、金币结算 | 客户端预测、插值物理权威 |
| MySQL 持久化账号与金币 | 多进程/多线程分片、跨服 |
| 单 HTML/JS 页面可玩 | 复杂 UI 框架、移动端 App |
| 配置文件启动（含 MySQL 等） | 运维后台 |
| 脚本热更（hotfix，逻辑不重启） | 跨服、多线程分片 |

### 3. 架构总览

```
┌─────────────┐   HTTP(静态页)    ┌──────────────────────────────┐
│  浏览器前端  │ ───────────────► │  FakeFish Server (单线程)     │
│  index.html │   WebSocket JSON │  FakeLua + net/http/mysql     │
│  + canvas   │ ◄─────────────── │  配置 → init/update/fini 帧循环│
└─────────────┘                  └──────────────┬───────────────┘
                                                │ async mysql
                                                ▼
                                         ┌────────────┐
                                         │   MySQL    │
                                         │  accounts  │
                                         └────────────┘
```

- **单进程单线程**：一个 FakeLua `State`，宿主按 flua 固定入口驱动帧循环——`Main.init()` 一次、`Main.update()` 每帧一次（帧内 `runtime.tick()` 推进 WS / HTTP / MySQL / timer）、`Main.fini()` 一次。每帧一次顶层 Call 是 fakelua frame arena 能重置的前提，也是内存不随运行时长单调上涨的原因（详见 §11）。
- **权威后端**：前端只发送意图（如移动方向）；位置、半径、吃球、金币变更一律由服务器计算并广播。
- **依赖**：以 CPM/子模块等方式引入 `esrrhs/fakelua`，业务脚本用 FakeLua 子集编写（`package`、无 metatable 等约束）。

### 4. 核心玩法规则

| 规则 | 说明 |
|------|------|
| 数值 | 每个角色只有一个数值：**金币 `gold`** |
| 体型 | `radius = f(gold)`，例如 `radius = base_r + k * sqrt(gold)`（具体公式进配置） |
| 移动 | 玩家发送方向/目标；服务器按速度积分更新位置，限制在地图边界内 |
| 碰撞 | 大球半径需 ≥ 小球半径 × `eat_ratio`（默认 1.05）且金币严格更大、圆心距小于大球半径 → 大吃小 |
| 吃球结算 | 大球 `gold += 小球.gold`；小球重置为 `initial_gold`，在安全区内随机空位复活 |
| 平局 | 默认 `eat_tie_equal: true`：双方金币相等（如都被毒圈扣到 0、半径同为下限）时按 player_id 较小者吞掉对方，避免互相卡死；置 `false` 则严格「必须金币更大」 |
| 下线 | 断开 WS 后角色离场；金币写回 MySQL。在线期间另有 `save_interval_s` 周期落盘兜底 |

### 5. 账号与数据

**表 `accounts`（见 `sql/schema.sql`）：**

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | BIGINT PK AI | 账号 ID |
| `username` | VARCHAR(32) UNIQUE | 登录名 |
| `password_hash` | VARCHAR(128) | 哈希后的密码（如 SHA256 + salt） |
| `gold` | BIGINT | 当前金币 |
| `best_gold` | BIGINT | 历史最高金币（排行依据） |
| `kills` / `deaths` | INT | 累计吞噬数 / 被吞数 |
| `created_at` / `updated_at` | DATETIME | 时间戳 |

- **注册**：先 `SELECT` 查重，用户名不存在才插入（仅允许 2–20 位字母/数字/下划线），初始 `gold = initial_gold`。
- **登录**：发 `SELECT` 校验密码 → 回填内存账号表 → 建立会话 → 加载金币 → 在场景中生成球；同账号在别处登录会踢掉旧会话。
- **持久化**：吞噬结算、每 `save_interval_s`（默认 20s）周期、断线/离场时写回；MySQL 不可达时全程降级内存模式。

### 6. 网络协议（WebSocket + JSON）

约定文本帧，每条消息为 JSON 对象，含 `type` 字段。

**C → S（客户端 → 服务器）**

| type | 字段 | 说明 |
|------|------|------|
| `register` | `username`, `password` | 注册 |
| `login` | `username`, `password` | 登录并进场 |
| `guest` | 可选 `name`, `token` | 游客免注册进场（`guest.enabled=true` 时可用）。不带凭证时服务端按 `guest.prefix` + 4 位随机数字生成昵称；带上次的 `name` + `token` 则复用同一游客、延续战绩 |
| `move` | `dx`, `dy`（number，长度 >1 自动归一化；NaN/Inf 拒收） | 移动意图方向 |
| `split` | 无 | 分裂：每个达条件的细胞分出一半，新细胞沿当前方向弹出 |
| `chat` | `content` | 发送世界聊天（服务器裁剪、限长并按玩家节流） |
| `get_chat` | 无 | 请求最近聊天历史 |
| `get_rank` | 可选 `limit`（默认 10，最大 20） | 请求历史最佳排行 |
| `hotfix` | `token`，可选 `modules[]` | 热更指定模块（省略 modules = 全部可热更模块）；token 须匹配 `server.hotfix_token` |
| `ping` | 可选 `t` | 心跳 |

> 服务器会踢掉 `game.conn_timeout_s`（默认 15 秒）内没有任何消息的空闲连接，客户端应周期发送 `ping` 保活。

**S → C（服务器 → 客户端）**

| type | 字段 | 说明 |
|------|------|------|
| `login_ok` | `player_id`, `name`, `gold`, `map`, `motd?`, `guest_token?` | 登录成功；`name` 为服务端认定的昵称（游客由服务端生成，客户端须以此为准）；`motd` 为当前登录公告（无公告时不带该字段）；`guest_token` 仅游客登录时携带，客户端存起来即可在下次打开时复用同一游客 |
| `login_fail` / `register_fail` | `reason` | 失败原因 |
| `snapshot` | `players[]`, `foods[]`, `powerups[]`, `zone`, `match` | 全量场景状态（zone 为当前安全区信息，match 为当前局信息） |
| `powerup` | `player_id`, `name`, `kind` | 道具拾取事件（kind: speed/shield/magnet） |
| `feast` | `x`, `y`, `count` | 金币雨事件：地图 (x,y) 附近散落 count 枚奖励金币豆；吃掉即消失，下一场开始时残豆清空（不会无限累积） |
| `zone` | `x`, `y`, `r`, `phase`, `holding`, `next_in`, `reset?` | 安全区变化：收缩到新半径或重置（reset=true） |
| `eat` | `eater_id`, `victim_id`, `eater_name`, `victim_name`, `gold` | 吃球事件（可驱动特效与击杀播报） |
| `you_died` | `gold`, `x`, `y`, `out?` | 自己被吃；一局制下 `out=true` 表示本局出局（不再复活，观战到本局结束），不带该字段时按旧语义原地复活 |
| `match_over` | `id`, `alive`, `winner?`, `winner_id?` | 本局结束：胜者昵称与 id（全员同时出局时无胜者字段） |
| `match_start` | `id`, `alive` | 新一局开始（局号递增），客户端据此清除结算面板 |
| `rank` | `list[]` | 历史最佳排行（按 `best_gold` 降序，来自 MySQL） |
| `hotfix_result` | `results[]`，或顶层 `ok=false, err` | 热更结果：每项 `{module, ok, err?}`；鉴权失败时为顶层错误 |
| `chat` | `name`, `content` | 世界聊天：某玩家发来一条消息 |
| `chat_history` | `list[]` | 进场时下发的最近聊天历史 |
| `error` | `reason` | 错误通知（如同账号在别处登录，旧连接被踢前下发） |
| `pong` | 无 | 对 `ping` 的心跳应答 |

`players[]` 元素示例：`{ id, cell, name, x, y, gold, r, bot?, fx? }`（cell 为细胞序号，每名玩家可有多条）。前端据此画圆、标金币/昵称；`bot: true` 表示 AI 机器人，`fx: speed/shield/magnet` 表示道具特效生效中。出局的玩家没有细胞，因此不会出现在 `players[]` 里。

`match` 元素示例：`{ id, state, remain, alive, winner_id?, winner_name? }`——`state` 1=进行中 / 2=结算中，`remain` 为本局剩余秒数（结算期为下一局倒计时），`alive` 为存活人数，`winner_*` 仅在结算期带上。

### 7. 服务器模块划分（FakeLua）

| 模块 | 职责 |
|------|------|
| `main` | 读配置、初始化 MySQL/WS/HTTP、进入 tick 循环 |
| `config` | 解析 YAML/TOML/INI（fakelua 已有），暴露端口、地图、公式参数 |
| `db` | 账号查询/插入、金币与战绩（best_gold/kills/deaths）更新、历史排行查询 |
| `auth` | 注册登录、会话绑定 `connid ↔ player`、用户名字符集校验 |
| `world` | 玩家实体表、移动积分、边界 |
| `bot` | AI 机器人（觅食/追击/逃跑/游荡），复用 World 实体与 Combat 结算 |
| `combat` | 碰撞检测与吃球结算 |
| `hotreload` | 热更编排：统一快照 → 调宿主 `host.compile_file` 重编译 → 状态迁移恢复 |
| `net_ws` | WS 收发包、JSON 编解码、广播 |
| `http_static` | 托管前端静态页 + HTTP JSON API（排行/统计/feed/pbf/motd/admin），gzip 协商压缩 |
| `feed` | `container.deque` 有界内存事件流（进场/击杀/金币雨），订阅事件总线，热更不丢 |
| `motd` | 登录公告：`io.open` 读写 `data/motd.txt`（写 `.tmp` + `os.rename` 原子替换），UTF-8 按字符限长 |
| `admin` | 管理接口：`hotfix_token` 鉴权 + `process.run` 执行配置白名单命令（无 shell、不可附参数）；`/api/health` 就绪探针、在线玩家 list/kick/say/save、审计 CSV 导出 |
| `ledger` | sqlite 事件账本：进场/金币雨等事件落库，供 `/api/events` 查询 |
| `audit` | `crypto.sha256` + sqlite 哈希链防篡改审计，外部注入或改动必被 verify 检出 |
| `webhook` | `http.request` 出站回调，把世界事件外发到配置的接收端 |
| `metrics` | `net.udp_server` 指标推送（注册/推送/注销，默认 :8092） |
| `redis_store` | redis ZSET 排行镜像与跨服聊天；redis 缺失时自动降级并 SKIP 相关用例 |
| `backup` | 加密世界备份信封：zstd 压缩 + AES-128-CBC + base64 + CRC32 + uuid，支持定时与剪枝 |

跨帧状态一律经 `server/store.lua` 落 C++ 堆（详见 §7.5）。

### 7.5 帧循环与跨帧状态

fakelua 没有 GC，frame arena 只在「顶层 Call 进入、重入计数归零」时重置，帧内产生的临时表与字符串随帧回收。因此：

- **帧边界**：每个模块提供 `persist()` / `restore()`（`Backup` 因对外 API 已有同名 `restore(v, actor)`，改称 `frame_persist` / `frame_restore`），由 `Main.persist_all()` / `Main.restore_all()` 显式编排——fakelua 不能按字符串动态取跨包函数，只能逐个列出。
- **唯一后端**：`server/store.lua`，底层是 State 持有的全局 NativeObject（`new_global_obj`，kv 在 C++ 堆）+ JSON 桥接（结构化状态编码成字符串存取，因为 container 拒绝存 Lua table）。取值统一走字符串键 `r["k"]`，避开热更后 spec 访问器失效的问题。
- **什么必须入库**：判据是**值的来源**，不是变量声明在哪。

  | 值的来源 | 跨帧 | 处理 |
  |---|---|---|
  | 编译期字面量（数字 / 字符串 / 文件级 table 构造） | 安全 | 留在文件级（fakelua 视其为常量，重新赋值会编译报错） |
  | 数字 / 布尔 | 安全 | 留在文件级 |
  | 运行期字符串（json/yaml 解码、拼接、从运行期 table 取出） | **失效** | 必须入库 |
  | 运行期 table / container / NativeObject 句柄 | **失效**（悬垂且非 nil） | 必须入库；对象本体（连接池、deque、PCG 随机流）存对象本身而非壳 |

- **回调上下文**：C++ 派发的 WS / MySQL / timer 回调与主循环共用同一份 JIT 副本（host 里 `disable_jit[JIT_TCC]=true`），但回调里创建的 table 仍不能跨帧存活——需要跨帧的一律写 Store，或只置标记、真正的构造留到主循环。

### 8. 配置（示例）

完整配置以 [`config.example.yaml`](config.example.yaml) 为准，关键项：

```yaml
server:
  http_port: 8080
  ws_port: 8081
  tick_ms: 50              # 逻辑帧间隔（20Hz）
  hotfix_token: ""         # 留空则拒绝一切热更请求
  hotfix_watch: false      # true 时自动检测脚本变更并热更

mysql:                     # 连不上时自动降级内存模式
  host: "127.0.0.1"
  port: 3306
  user: "root"
  password: ""
  db: "fakefish"

game:
  map_width: 2000
  map_height: 2000
  initial_gold: 100
  move_speed: 160
  radius_base: 15
  radius_k: 2.5            # r = base + k * sqrt(gold)
  eat_ratio: 1.05          # 大球半径需 >= 小球 * ratio 才可吃
  eat_tie_equal: true      # 同金币时按 player_id 裁决，避免双 0 卡死
  bot_count: 3             # AI 机器人数量，0 关闭
  bot_max_gold: 2000
  conn_timeout_s: 15       # 无消息（及建连不登录）超时踢除
  save_interval_s: 20      # 在线玩家金币周期落盘秒数，0 关闭
  powerup_count: 5
  fx_speed_s: 6            # 加速 x1.5
  fx_shield_s: 5           # 护盾免吞
  fx_magnet_s: 8           # 磁铁拾取半径 x4
  feast_interval_s: 120    # 金币雨间隔，0 关闭
  zone_enable: true        # 动态安全区
  zone_initial_radius: 1500
  zone_min_radius: 250
  zone_shrink_ratio: 0.7
  zone_shrink_interval_s: 60
  zone_hold_s: 30
  zone_dps: 20             # 圈外每秒流失金币
  split_max_cells: 8       # 分裂球
  split_min_gold: 100
  split_impulse: 480
  split_friction: 3.2
  merge_cooldown_s: 12
  chat_enable: true        # 世界聊天
  chat_max_len: 80
  chat_history: 20
  chat_cooldown_s: 2

feed:                      # 内存事件流（container.deque）
  enabled: true
  capacity: 50             # 保留最近 N 条，钳制 1-200

motd:                      # 登录公告（io 原子写文件）
  enabled: true
  path: data/motd.txt
  max_len: 200             # UTF-8 字符数，钳制 1-1000

admin:                     # 管理接口（复用 server.hotfix_token 鉴权）
  enabled: true
  run_timeout_ms: 3000     # 单命令超时，上限 10000
  commands:                # 进程白名单：客户端只能选名字，不能附加参数
    ping: ["echo", "fakefish-pong"]

audit:                     # 管理操作防篡改审计链（sqlite + crypto.sha256）
  enabled: true
  path: data/audit.db      # DELETE 日志模式：外部进程改动对 verify 立即可见

backup:                    # 加密世界备份（zstd + AES-128-CBC + base64 + crc32）
  enabled: true
  dir: data/backups
  aes_key: "0123456789abcdef"  # 必须 16 字符（fakelua crypto 绑定仅开放 AES-128）
  keep: 10                 # 自动保留份数 1-50

log:                       # 文件日志（fakelua log 模块）
  enabled: true
  path: data/logs/server.log
  level: info              # trace/debug/info/warn/error
```

启动：`./fakefish --config=config.yaml`（或由 `flua` 加载入口脚本）。

### 8.5 HTTP API（JSON / protobuf / gzip）

静态页之外，同一 HTTP 端口提供只读接口（带 CORS，便于外部工具/看板接入）：

| 路由 | 说明 |
|------|------|
| `GET /api/rank?limit=N` | 历史最佳排行（`best_gold` 降序，limit 1-20，来自 MySQL/内存缓存）；`?scope=global` 读 Redis 全局榜 |
| `GET /api/rank.csv` | 同数据的 CSV 导出（`csv.encode` 自动转义） |
| `GET /api/stats` | 服务器统计：在线人数、机器人数、运行时长、地图尺寸 |
| `GET /api/health` | 免鉴权存活/就绪探针：uptime、online/bots、`components`（ledger/audit/backup/redis 布尔、db_mode/db_connected）、最近备份时间戳 |
| `GET /api/events?type=&limit=` | SQLite 事件流水（type 白名单 enter/kill/feast，limit 1-100，detail 为内嵌 JSON） |
| `GET /api/feed?limit=N` | 内存事件流（deque 最近 N 条：enter/kill/feast，limit 钳 1-100，默认 20） |
| `GET /api/world.pbf` | protobuf3 二进制世界快照（`WorldSnapshot{repeated PlayerCell,...}`，Content-Type: application/x-protobuf） |
| `GET /api/motd` | 当前登录公告（无公告时 `motd: null`） |
| `GET /api/codec/selftest` | `serialize` 二进制 + `text_encode` 文本往返自检，返回 `bin_equal/text_equal` |
| `POST /api/admin/run` | 执行配置白名单命令，body `{token, cmd}`，返回 `{stdout, stderr, exit}` |
| `POST /api/admin/motd` | 更新/清空公告，body `{token, motd}`（motd 为 null 清除并删文件） |
| `POST /api/admin/backup` | 加密备份管理，body `{token, action: create\|list\|inspect\|restore\|delete\|status\|schedule, id?, reason?, interval_s?}`；schedule 动态设定定时备份周期（0 关，1-86400 秒），status 查调度与最近备份 |
| `POST /api/admin/players` | 在线玩家管控，body `{token, action: list\|kick\|say\|save, id?/name?, reason?, message?}`；kick 两阶段下发自定义原因再断链，say 为全服系统公告，save 立即落盘金币 |
| `GET /api/audit?token=&limit=&format=csv` | 防篡改审计链最近记录（新→旧，limit 钳 1-200）；`format=csv` 导出 text/csv（`csv.encode` 转义） |
| `GET /api/audit/verify?token=` | 从头重放 SHA-256 哈希链，返回 `{ok, count, broken?}`，任何外部改动可检出 |
| `GET /api/admin/logs?token=&lines=` | 读取文件日志尾部（上限 64KB/500 行） |
| `GET /api/admin/config?token=&format=` | 脱敏配置导出，`json`（全量）/`toml`/`ini`（标量两段），敏感键打码 `***` |

示例：

```bash
curl http://127.0.0.1:8080/api/rank?limit=5
curl http://127.0.0.1:8080/api/stats
curl http://127.0.0.1:8080/api/feed?limit=20
curl --compressed http://127.0.0.1:8080/api/world.pbf -o world.bin
curl -X POST http://127.0.0.1:8080/api/admin/run \
  -H 'Content-Type: application/json' \
  -d '{"token":"your_token","cmd":"ping"}'
```

**gzip 协商压缩**：所有 `200` 响应在 body ≥ 128 字节、非 `image/*` 且请求头 `Accept-Encoding` 含 `gzip`（q 值非 0）时，自动以 `compress.gzip_compress` 压缩并返回 `Content-Encoding: gzip`、`Vary: Accept-Encoding`；压缩失败 pcall 兜底回退原文。

**管理接口约束**：必须 POST 且 `token` 匹配 `server.hotfix_token`（未配置 token 时一律 403）；`cmd` 只能是 `admin.commands` 里登记的名字，argv 完全来自配置（无 shell 拼接、不可附加参数），超时返回错误。MOTD 按 UTF-8 字符限长，拒绝 CR 与控制字符，原子落盘。

未知 `/api/*` 路由返回 404 JSON；`../` 目录穿越一律 403。

### 8.6 热更（Hotfix）

服务器运行中替换脚本逻辑、不重启进程、不断连接。

**机制**

- FakeLua 的跨包调用在运行时按函数名查找（`FakeluaCallByName`）；对同一 `State` 重新 `CompileFile` 会 Merge 替换同名函数地址，此后新调用即命中新版本。
- 可热更模块：`combat`（纯函数无状态）、`world`、`bot`、`feed`（有状态）。`config/db/net_ws/http_static/main/hotreload` 持有原生资源句柄或正处于调用栈中，不允许热更。
- 有状态模块实现 `hotfix_save()` 与 `hotfix_restore(snap)`。重编译前由旧代码产出快照，重编译后由新代码迁移状态。
- `world` 热更时 `bot` 作为伴随模块同步迁移（玩家表整体重建后，bot 持有的旧引用会失效），按玩家 id 到新世界重新绑定。
- 关键点：静态 key 的 table 构造器会被编译器特化成 spec 表（访问函数位于模块 .so）。因此状态迁移时用 `pairs` 遍历旧表（直接读内部数组、不触发 spec 间接调用），并用「空 `{}` + 动态赋值」在新 .so 上下文重建所有表；快照跨新/旧代码传递时也只能用字符串键（`s["k"]`）读取，静态键 `s.k` 会走进旧 .so 访问器直接崩溃（`feed` 热更的既有教训）。NativeObject（deque/random/句柄）由 State 持有，快照中原样交出、恢复时挂回 upvalue 即可，对象身份保持。
- 任一模块编译失败：旧代码继续运行，不做恢复，错误在 `hotfix_result` 中逐项报告。

**用法**

配置 token（`server.hotfix_token`，留空则拒绝一切请求），然后通过 WebSocket 发送：

```json
{ "type": "hotfix", "token": "your_token", "modules": ["combat", "world"] }
```

`modules` 省略表示全部可热更模块。回复：

```json
{ "type": "hotfix_result", "results": [ { "module": "combat", "ok": true } ] }
```

也可把 `server.hotfix_watch` 置为 `true`：服务器每秒比对可热更脚本文件内容，检测到变更即自动热更，结果写入服务器日志。

### 9. 前端表现

- 单页：全屏 Canvas + 进场遮罩。全游客模式，没有账号/密码表单。
- 打开页面即连 `ws://host:ws_port` 并发 `type=guest` 进场（`guest_token` 存 localStorage，下次打开复用同一游客、延续战绩）；`login_ok` 后进入游戏循环。
- 遮罩只在连接建立前、断线后或服务端拒绝时露出，上面的按钮用于重新进场。
- 键盘 WASD / 方向键 → 发 `move`；按 `snapshot` 渲染所有球。
- 不做权威计算；一局制下被吃即出局，按 `you_died` 的 `out=true` 提示「观战到本局结束」。
- 右上角常驻局状态：第 N 局 / 剩余秒数（结算期为下一局倒计时）/ 存活人数；本局结束时中央弹出结算面板（吃鸡者或「无人幸存」）。

### 10. 技术约束（来自 FakeLua）

- 单线程 `State`；异步 IO 靠 `runtime.tick()`。
- 无 coroutine / metatable；模块用 `package "Name"`。
- 长期数据走 `Store`（C++ NativeObject / JSON 桥接），不要依赖跨帧 Lua table（判据见 §7.5）。
- 网络：`net.ws_server`；库：`mysql.connect` / pool；配置：`yaml`/`toml`/`ini`；消息：`json`。

### 11. 运行时资源占用（实测）

> 数据来自 macOS（Apple 硅）+ 本地 MySQL，GCC JIT 后端，`bot_count` 与连接数见各行。
> 数量级结论在不同平台一致，绝对值随机器与负载而变。

| 场景 | 常驻内存（RSS） | 内存增长 | CPU（单核） |
|---|---|---|---|
| 空载：`bot_count: 0`、无客户端 | ~22.5 MB | +144 KB / 180 s（< 1 KB/s） | ~1.2 % |
| 负载：`bot_count: 3` + 3 个持续移动的客户端 | ~23.7 MB | +208 KB / 100 s（≈ 2 KB/s） | ~1.9 % |

- **冷启动约 30 s**：几乎全部是 20 个 `server/*.lua` 的 GCC JIT 编译，编译完成前不监听端口；热更只重编译被点名的单个模块，毫秒级生效。
- **帧率**：目标 20 Hz（`tick=50ms`），实测广播 ~18.1 次快照/秒。
- **HTTP**：本机 loopback 下 `/api/stats` 与静态首页各约 40 ms（含 fakelua 处理与 gzip 协商）。
- **长跑**：每帧一次顶层 Call 让 frame arena 得以重置，帧内临时对象随帧回收；跨帧状态固定落在 C++ 堆（§7.5），因此稳态内存不随运行时长单调上涨。

---

## 开发计划

### Phase 0 — 仓库与脚手架

- [x] GitHub 仓库重命名：`fake_game_server` → **`fakefish`**
- [x] 清空旧 C++/fake 多进程框架代码
- [x] 本设计文档与开发计划写入 README
- [x] 接入 `esrrhs/fakelua`（通过 Modern CMake `find_package(fakelua REQUIRED)`）
- [x] 最小可运行入口：宿主程序 `host/main.cpp` 加载配置与 `server/main.lua`，按 `init` / `update` / `fini` 驱动帧循环（帧内 `runtime.tick`）
- [x] `.gitignore`、目录约定、`config.example.yaml`

**项目目录结构：**

```
fakefish/
  README.md
  config.example.yaml
  config.yaml             # 本地运行配置（自动被 git 忽略）
  docker-compose.yml      # 可选：一键拉起 MySQL 容器
  sql/schema.sql          # 数据库初始化表结构
  host/
    main.cpp              # C++ 宿主入口，初始化 FakeLua State 并启动脚本
  server/                 # 权威服务端 FakeLua 业务脚本
    main.lua              # 服务端帧循环与模块编排（init/update/fini + persist_all/restore_all）
    store.lua             # 跨帧状态唯一后端（NativeObject + JSON 桥接）
    config.lua            # YAML 配置解析与管理
    db.lua                # MySQL 连接池与内存回退存储
    auth.lua              # SHA256 密码哈希、用户注册与鉴权
    world.lua             # 实体状态、移动积分、边界与金币豆刷新
    bot.lua               # AI 机器人（觅食/追击/逃跑/游荡）
    combat.lua            # 质量/半径公式与大鱼吃小鱼碰撞判定
    hotreload.lua         # 运行中脚本热更编排（快照/重编译/状态迁移）
    net_ws.lua            # WebSocket 路由、事件分发与 20Hz 场景快照广播
    http_static.lua       # HTTP 静态前端托管 + JSON API（rank/stats）
    ledger.lua            # sqlite 事件账本（enter/feast 落库与 /api/events）
    audit.lua             # crypto.sha256 防篡改审计链
    webhook.lua           # http.request 出站 Webhook
    metrics.lua           # net.udp_server 指标推送
    redis_store.lua       # redis ZSET 排行镜像与跨服聊天（缺失自动降级）
    feed.lua              # container.deque 有界内存事件流
    motd.lua              # io + os.rename 原子公告
    backup.lua            # zstd + AES-128-CBC 加密世界备份信封
    admin.lua             # process.run 白名单运维口、健康探针、在线玩家管控
  client/                 # fake2d (WebGL2 WASM) + FakeLua 前端源码
    fake2d.json           # fake2d 项目配置
    scripts/main.lua      # 全引擎内 UI、WebSocket 客户端、果冻变形/特效、摇杆与音效
    assets/               # 精灵贴图、音效与中文字体子集
  web/                    # 构建产物目录（不入库，由 bash scripts/build-web.sh 生成）
  scripts/                # 测试清单与 CI 辅助脚本
    e2e-main.txt          # 主阶段 E2E 用例清单（22 个，唯一真源）
    e2e-bots.txt          # 机器人阶段 E2E 用例清单（2 个）
    run_e2e_suite.sh      # 按清单逐条执行，失败即非零退出
    check_e2e_coverage.sh # 双向校验用例与清单一致（防漏登）
  test_client.js          # 端到端 WebSocket 连通与同步
  test_auth.js            # 鉴权/会话健壮性（畸形包、NaN/Inf、同账号互踢、挂连清理）
  test_combat.js          # 双客户端大鱼吃小鱼吃球与复活验证
  test_api.js             # HTTP JSON API 与目录穿越防护
  test_powerup.js         # 道具拾取与特效验证
  test_feast.js           # 金币雨世界事件（含残豆清理）验证
  test_zone.js            # 动态安全区收缩与圈外伤害验证
  test_split.js           # 分裂/合体机制验证
  test_hotfix.js          # 运行中热更（含机器人场景）验证
  test_bots.js            # AI 机器人与历史排行验证
  test_match.js           # 一局制：缩圈到 0 / 吃鸡 / 自动开新局（机器人阶段，需对手）
  test_persist.js         # 跨重启登录持久化（隔离端口第二实例，无 MySQL 自动 SKIP）
  # …另有 ledger / audit / webhook / redis / feed / protobuf / http_compress /
  #   admin / backup / config_export / metrics / admin_ops 共 12 个 E2E，
  #   全部登记在 scripts/e2e-main.txt
  CMakeLists.txt          # 工程构建配置（Modern CMake find_package）
```

### Phase 1 — 基础设施

- [x] MySQL schema + 连接/连接池封装（支持无 MySQL 环境自动降级内存模式）
- [x] 注册 / 登录（含 SHA256 密码哈希）
- [x] WebSocket 握手与 JSON 路由骨架
- [x] HTTP 托管 `web/`（自动解析 MIME 类型托管静态页）

### Phase 2 — 世界与玩法

- [x] 玩家进场：按金币算半径、随机出生点
- [x] 移动积分 + 地图边界 + 场景散落金币豆（自动拾取与补给）
- [x] 碰撞检测 + 吃球 + 复活重置
- [x] 状态广播（20Hz 场景全量快照与事件推送）
- [x] 金币回写 MySQL（吃球实时结算落盘 + 离场自动保存）

### Phase 3 — 前端可玩

- [x] 进场 UI：打开页面即以游客身份入场（无账号/密码表单）
- [x] Canvas 渲染球、霓虹光晕、昵称、金币标签、排行榜 HUD
- [x] 输入监听（WASD / 方向键 / 鼠标跟随） → 上报 `move`；处理 `snapshot` / `eat` / `you_died`
- [x] 断线重连与被吃复活提示

### Phase 4 — 打磨

- [x] 参数调优（动态质量减速机制、动态半径缩放、金币豆拾取）
- [x] 基础反作弊：移动方向向量长度归一化（防止超速作弊）
- [x] Docker Compose（`docker-compose.yml`）一键启动 MySQL
- [x] 端到端自动化测试脚本（`test_client.js`, `test_combat.js`）

### Phase 5 — 世界生命感与竞技留存

- [x] AI 机器人（`server/bot.lua`）：配置 `game.bot_count` 控制数量，具备觅食、追击猎物、逃离威胁、随机游荡四种行为；金币达到 `bot_max_gold` 软上限后只游荡，避免一家独大
- [x] 机器人复用玩家实体管线：快照带 `bot: true` 标记，前端画布与排行榜显示 🤖 标识；机器人不落盘、不计战绩
- [x] 持久化历史排行：`accounts` 表新增 `best_gold` / `kills` / `deaths` 列；每次吃球/被吃/离场实时结算落盘
- [x] 新增 `get_rank` / `rank` 协议：异步查询 MySQL Top N（无 MySQL 时降级内存排行），前端「⭐ 历史最佳」面板每 10 秒刷新
- [x] 安全加固：用户名限制为 2-20 位字母/数字/下划线（杜绝 SQL 注入）
- [x] 端到端测试脚本（`test_bots.js`）并纳入 CI

### Phase 6 — 可观测性与健壮性

- [x] HTTP JSON API：`GET /api/rank?limit=N` 历史排行、`GET /api/stats` 在线人数/机器人数/运行时长/地图尺寸；带 CORS 便于外部看板接入
- [x] 心跳超时踢人：`game.conn_timeout_s`（默认 15s）内无任何消息的连接被服务端主动断开，正常清理与落盘
- [x] 击杀播报：`eat` 事件附带双方昵称，前端顶部事件流展示最近 5 条；历史排行显示击杀数
- [x] 修复目录穿越防护：fakelua 的 `string.find` 走 ECMAScript 正则（boost::regex），Lua 模式转义 `%.` 语义不同导致旧检查失效，改用 plain 子串查找
- [x] 端到端测试脚本（`test_api.js`）并纳入 CI

### Phase 7 — 道具系统

- [x] 地图道具（`game.powerup_count`，默认 5 个）：**⚡ 加速**（移速 x1.5，6s）、**🛡️ 护盾**（免疫吞噬，5s）、**🧲 磁铁**（金币豆拾取半径 x4，8s），持续时间可配（`fx_speed_s` / `fx_shield_s` / `fx_magnet_s`）
- [x] 护盾接入吞噬结算：持盾者不可被吃，到时自动失效；磁铁/加速分别在拾取与移动管线生效
- [x] 快照广播道具位置与种类（`powerups[]`）及玩家当前特效（`fx` 字段）；拾取事件 `powerup` 实时广播
- [x] 前端：旋转菱形道具、玩家特效虚线光环、拾取 Toast 与飘字
- [x] Bot AI 顺路捡道具（威胁 > 猎物 > 道具 > 觅食优先级）
- [x] 端到端测试脚本（`test_powerup.js`）并纳入 CI

### Phase 8 — 定时器与世界事件

- [x] 接入 fakelua `timer.set_heartbeat`（1s 全局心跳，按函数名派发回调）：每 5s 刷新排行缓存、每 `game.feast_interval_s` 触发金币雨，替代帧计数调度
- [x] 金币雨（Gold Rain）：随机区域散落 30 枚奖励金币豆（`feast_bonus`），吃掉即消失不重生；广播 `feast` 事件，前端横幅公告 + 场景飘字
- [x] 回调约束贯彻：timer 回调只写运行时表字段/内容，所有 ws 发送留在主循环（规避 Linux 回调内 send 静默失败）
- [x] 心跳超时踢人保留帧驱动（`close_connection` 会同步派发 close 事件，避免嵌套派发风险）
- [x] 端到端测试脚本（`test_feast.js`）并纳入 CI（CI 中 feast 间隔被 sed 调快至 12s）

### Phase 9 — 动态安全区（收缩毒圈）

- [x] 安全区为地图中央的圆，初始覆盖全图（`zone_initial_radius`），按 `zone_shrink_interval_s` 周期性收缩（半径乘 `zone_shrink_ratio`），可经 `zone_enable: false` 关闭
- [x] 收缩到 `zone_min_radius` 后进入保持期（`zone_hold_s`，边界红色脉动），随后重置为初始圈开始新一轮
- [x] 球心在圈外持续流失金币（`zone_dps`，小数累积），金币与半径实时重算，不会致死
- [x] 快照携带 `zone` 字段，收缩/重置广播 `zone` 事件；前端渲染安全圈边界、圈外红色区域与圈外屏幕红雾
- [x] Bot AI 最高优先级规避：圈外或贴近圈边即朝圈心移动
- [x] 端到端测试脚本（`test_zone.js`）并纳入 CI（CI 中收缩/保持节奏被 sed 调快至 12s/6s）
- [x] 修复 fakelua codegen bug：原生 while 条件里的 `#t` 被求值一次复用导致越界（详见 docs/fakelua-pitfalls.md P1-9）

### Phase 10 — 分裂球

- [x] 玩家由多个细胞组成：发送 `split`（默认空格键）后，每个细胞分出一半金币、新细胞沿当前方向高速弹出；受 `split_max_cells`（默认 8）与 `split_min_gold` 限制
- [x] 同体细胞互不相吃；分裂冷却 `merge_cooldown_s`（默认 12s）结束后，细胞间产生温和吸附力自动靠拢，交叠即合体（金币加权取中心）
- [x] 细胞可被**部分吞噬**：被吃掉一个细胞不判死亡，仍可继续操作；全部细胞被吃才整体复活（eat 事件带 `full`/`partial`）
- [x] 快照 `players[]` 每个细胞一条、带 `cell` 序号；前端 HUD 金币按全部细胞求和，排行榜按玩家聚合，相机跟随细胞质心
- [x] Bot AI：猎物很近且优势明显时主动分裂扑杀，冷却后经吸附自动合体
- [x] 端到端测试脚本（`test_split.js`）并纳入 CI

### Phase 11 — 世界聊天

- [x] 玩家可发送世界聊天：服务器裁剪空白、限制长度（`chat_max_len`，默认 80）、按玩家节流（`chat_cooldown_s`，默认 2s），广播给所有在线玩家
- [x] 服务端保留最近消息（`chat_history`，默认 20 条），新玩家进场发送 `get_chat` 即收到 `chat_history`
- [x] 前端左下角聊天面板：Enter 打开输入、Enter 发送、Esc 关闭；输入激活时暂停移动上报，避免按键冲突
- [x] 快捷表情按钮（👋😄🙏👍🆘）一键发送；自己的消息右对齐高亮，新消息面板短暂提亮
- [x] 可经 `chat_enable: false` 关闭

### Phase 12 — 热更

- [x] 宿主注册原生函数 `host.compile_file`：运行中对同一 State 重编译单模块（Merge 替换同名函数地址）
- [x] `hotreload` 模块编排：编译前统一快照 → 编译 → 新代码状态迁移；单模块失败不阻断其他模块
- [x] `world`/`bot` 实现 `hotfix_save`/`hotfix_restore`；bot 按 id 重绑，作为 world 热更的伴随模块
- [x] 迁移时以 pairs 遍历旧 spec 表、在新 .so 上下文重建为 plain table，规避 spec 函数指针失效
- [x] `server.hotfix_token` 鉴权、`server.hotfix_watch` 文件变更自动热更
- [x] 端到端测试脚本（`test_hotfix.js`，含机器人场景）并纳入 CI

### Phase 13 — 持久化闭环与会话健壮性

- [x] **登录/注册真正读 MySQL**：`DB` 新增异步鉴权流水线（单飞队列 + 包内全局回调），登录先发 `SELECT` 校验密码、回填内存表；重启服务器后老账号可正常登录、战绩不再静默丢失（此前 `get_account` 只查内存，是持久化链路最后一个断点）
- [x] 注册前先 `SELECT` 查重：库中已存在的用户名返回 `register_fail`，不再依赖 INSERT 唯一键冲突静默失败
- [x] 降级语义保持：启动时/查询中 MySQL 不可达（`pool:acquire` 失败或查询报错，2s 超时）时自动按内存模式处理，登录不卡死
- [x] 内存账号 id 段改从 900000 起，与 MySQL 自增 id、机器人 id（800000 段）区隔
- [x] 同账号在新连接登录：旧连接收到 `error`（账号已在别处登录）后于下一帧被断开，两个连接不再同时控制一个球；同一连接切换账号时旧账号先落盘离场
- [x] WS recv 全分发 pcall 兜底 + 字段类型守卫（`move` 非数值、`get_rank.limit` 非数值、`login/register` 非字符串），畸形包不再在 C++ 回调上下文抛错
- [x] 修复 `login_ok.gold` 恒为 nil 的死字段（多细胞重构遗留），改为全部细胞金币之和
- [x] 安全复活点：重生/进场优先落在安全区内且不与现存细胞交叠；连锁合体继承较早 `born`，8 细胞合体不再逐级重等冷却；Bot 觅食感知金币雨奖励豆；`add_death` 内存表对称更新
- [x] 踢人周期改按累计时间判定，不再硬编码 20Hz
- [x] 新增 `test_auth.js`（畸形包/踢人）与 `test_persist.js`（拉起隔离端口的第二实例验证跨重启登录，无 MySQL 自动 SKIP）并纳入 CI；`npm test` 与 CI 清单对齐

### Phase 14 — 长跑稳定性与边界加固

- [x] **金币雨残豆清理**：每场开始先清空上一场未吃完的奖励豆（此前只增不减，20Hz 全量快照与 Bot 扫描随运行时长单调膨胀），feast 后食物数封顶在基础 80 + 当届 30
- [x] **随机数播种**：启动 `math.randomseed(os.time())`（fakelua `math.random` 底层 `std::rand()` 默认种子恒为 1，不播种则每次重启豆子/道具/出生点布局完全相同）
- [x] **在线金币周期落盘**：每 `save_interval_s`（默认 20s，可配 0 关闭）把在线玩家金币批量写库，把异常退出（SIGTERM/崩溃/-9）的进度损失窗口压到一个周期，不再只靠吞噬/离场落盘
- [x] **只建连不登录的连接清理**：连接表记录建连时间，建连超过 `conn_timeout_s` 仍未进场即断开（发消息不续期），防止挂起 TCP 永久占满 maxconn
- [x] **异步鉴权队列上界**：同一连接已有在途登录/注册 SELECT 时拒绝新请求并提示稍后重试，慢 MySQL 下单连接无法把队列灌到无界，队列长度被钉在 maxconn 以内
- [x] **move 方向 NaN/Inf 守卫**：`type==number` 之外再做有限性判定（fakelua 无 `math.huge`，用 `x==x and x*0==0` 同时排除 NaN 与 ±Inf），杜绝 NaN 坐标绕过边界钳制并污染全体快照
- [x] **测试加固与卫生**：修复 `test_persist.js` 用户名超 20 字符上限的确定性失败；`test_split.js` 吃豆阶段改为按金币状态判定、短预算重选最近豆，容忍共享 CI runner 的帧速抖动；移除与 `test_combat.js` 重叠且无硬断言的 `test_gameplay.js`

### Phase 15 — P2 协议/前端收尾与 CI 提速

- [x] **修复前端致命语法错误**：`web/game.js` 聊天暂停移动分支误用 Lua 不等号 `~=`（JS 中为非法 token），导致整个脚本无法解析、页面所有交互失效；Node WS 测试不加载浏览器 JS 故长期漏网。改为 `!==` 并在 CI 双平台增加 `node --check web/*.js` 语法门禁
- [x] **前端展示 error 帧**：同账号在别处登录被踢时，旧连接展示服务端下发的具体原因（toast + 登录框错误文字），不再只提示笼统的「与服务器连接已断开」
- [x] **`get_rank` 边界钳制对齐 HTTP API**：limit 非数值/NaN 走默认 10、小数向下取整、钳制到 1–20（此前只有上沿，0/负数返回空榜，NaN 会让缓存整榜外泄）；`test_auth.js` 增加全套边界断言
- [x] **CI fakelua 编译缓存（P3）**：先解析上游 commit SHA，按 `fakelua-<OS>-<SHA>` 缓存整个安装产物到 `$HOME/flua-install`，命中即跳过 fakelua 全量编译；fakefish 构建经 `CMAKE_PREFIX_PATH` 指向缓存前缀，上游未更新时 CI 不再重复全量 JIT 构建

### Phase 16 — fakelua 原生能力全量接入（事件总线 / crypto / sqlite / http / net.udp / random PCG / utf8 / url / csv / redis）

- [x] **事件总线解耦（`event.on/emit`）**：吞噬/淘汰/金币雨/聊天/进场统一发 `game.*` 事件，`NetWs` 广播、Ledger 记账、Webhook 外发、Redis 跨服转发全部改为订阅者，主循环不再直接调用各旁路模块；订阅均传包内具名函数，`emit` 异常逐路 pcall 兜底
- [x] **SQLite 事件流水账本（`sqlite.open/prepare/bind/step`）**：进场（区分玩家/机器人）、完全击杀、金币雨三类事件经预处理语句落 `data/events.db`（WAL + busy_timeout 支持多实例并发），新增 `GET /api/events?type=&limit=`（type 白名单、limit 1–100 钳制、detail 为内嵌 JSON）
- [x] **出站 Webhook（`http.request`）**：完全击杀/金币雨异步 POST JSON 到配置 URL，具名回调只记日志；空 URL 关闭，请求失败不影响游戏主链路；`test_webhook.js` 以内建 HTTP 接收端 + 隔离子实例验证
- [x] **UDP 指标推送口（`net.udp_server`）**：采集器发任意 UDP 包登记为 peer，服务端每 `interval_s` 推送在线数/机器人/运行时长/WS 收发包数 JSON，支持 `unregister`；`test_metrics.js` 用 node `dgram` 验证注册/推送/注销
- [x] **crypto 随机盐口令**：`auth.lua` 弃用固定盐 SHA256，改为 `crypto.uuid()` 每账号随机盐，存储格式 `v2:<salt>:<sha256(salt:password)>`；旧哈希账号在登录成功时透明识别、校验并升级（内存 + MySQL 异步回写），注册/登录流程零数据迁移
- [x] **PCG 多流随机（`random.new` + `get_state/set_state`）**：出生点/补给换位、金币雨、Bot AI 各一路独立 PCG，杜绝跨系统随机关联；三路 64-bit 状态纳入 world/bot 热更快照，热更后回放同一序列
- [x] **utf8/url/csv 应用**：聊天限长改为按 UTF-8 字符截断（`utf8.len/offset`，旧按字节逻辑会把汉字切成半个乱码，非法字节直接丢弃）；HTTP query 统一走 `url.decode_query`；新增 `GET /api/rank.csv`（`csv.encode` 自动转义）；`/api/rank?scope=global` 读取 Redis 全局榜
- [x] **可选 Redis（`redis.connect/command`）**：全局排行 ZSET 镜像（ZADD + 裁剪 + ZREVRANGE 周期流水线）与跨服世界聊天（LPUSH/LTRIM + LRANGE 拉模式，按消息 id 去重、仅转发外服消息）；连接失败/未配置静默降级。考虑 fakelua redis 封装的一次性命令回调模型，未使用 SUBSCRIBE 长订阅；`test_redis.js` 用裸 RESP 注入外服消息验证，无 Redis 自动 SKIP
- [x] **CI 与测试**：Linux 增 redis:7 service、macOS `brew install redis` 并启动；JS 语法门禁扩到 `test_*.js`；新增 5 个 E2E（ledger/chat_utf8/metrics/webhook/redis）并把 csv/events 断言并入 `test_api.js`

### Phase 17 — fakelua 剩余原生模块接入（compress / protobuf / serialize / container.deque / io / process）

- [x] **gzip 协商压缩（`compress.gzip_compress`）**：所有 200 响应在 body ≥ 128B、非图片且 `Accept-Encoding` 含 `gzip`（解析 q 值，q=0 不压）时自动压缩，补 `Content-Encoding: gzip` 与 `Vary: Accept-Encoding`，pcall 失败回退原文；`test_http_compress.js` 验证逐字节往返、无 AE 原文、q=0 回退、小响应不压
- [x] **protobuf 世界快照（`protobuf.load/encode`）**：内置 proto3 schema（`PlayerCell`：int64 id/gold、double x/y/r、bool bot；`WorldSnapshot`：repeated PlayerCell + online/bots/ts/地图尺寸），`GET /api/world.pbf` 下发二进制帧；`test_protobuf.js` 用 Node 手写 varint 解码器逐字段断言（零值标量 proto3 不上线，按默认值处理）
- [x] **container.deque 内存事件流**：新增 `feed.lua`，原生有界环形缓冲订阅 `game.enter/game.eat(仅 full)/game.feast`，条目存预编码 JSON 字符串（容器不能存 Lua table），`GET /api/feed?limit=` 查询；`feed` 支持热更（deque 为 State 持有 NativeObject，热更不丢），热更后事件订阅按名命中新代码——实现过程中修复了快照表用静态键访问导致的重编译后崩溃
- [x] **io 登录公告（MOTD）**：新增 `motd.lua`，`data/motd.txt` 持久化，`io.open` 读、写 `.tmp` + `os.rename` 原子替换，UTF-8 按字符限长（默认 200，钳 1-1000），拒绝 CR/控制字符，清空即删文件；`login_ok` 有公告时带 `motd` 字段，`GET /api/motd` 匿名可查
- [x] **process 白名单管理接口**：新增 `admin.lua`，`POST /api/admin/run` 复用 `hotfix_token` 鉴权，命令只能选配置登记名、argv 完全来自配置（无 shell、不可附参数），`process.run` 同步返回 stdout/stderr/exit，超时 3s（上限 10s）；`POST /api/admin/motd` 更新公告
- [x] **serialize 编解码自检**：`GET /api/codec/selftest` 用 `serialize.encode/decode` 与 `text_encode/text_decode` 对含中文/浮点/布尔/数组/嵌套表的样例做深比较往返
- [x] **CI 与测试**：新增 4 个 E2E（feed/protobuf/http_compress/admin）接入双平台 CI 阶段一，`package.json` 的 test:all 与全部 test 脚本同步补全为 20 个用例

### Phase 18 — 运维安全增强（sqlite 哈希链审计 / zstd+AES 加密备份 / 文件日志 / 脱敏配置导出）

- [x] **防篡改审计链（`crypto.sha256` + sqlite）**：新增 `audit.lua`，管理动作（`admin.run`/`admin.motd`/`backup.*`/热更）追加记录 `hash = sha256(prev_hash|ts|actor|action|target|detail)`，首条接 GENESIS；`GET /api/audit` 查最近记录、`GET /api/audit/verify` 重放全链并报告首个断裂点。审计库刻意用 DELETE 回滚日志而非 WAL，且 verify/list 走现开现关的短连接：WAL 长连接的读视图会冻结在自身最近写事务的时点，外部进程（sqlite3 CLI/DBA 工具）的篡改不可见；虚拟共享卷（virtiofs）也不支持 WAL 所需的共享内存 mmap（第二连接 SQLITE_IOERR）
- [x] **加密世界备份信封（`compress.zstd` + `crypto.aes_encrypt_cbc` + `base64` + `crc32` + `uuid` + `random` PCG）**：新增 `backup.lua`，采集 MOTD/世界统计/Top100 排行/事件流水/事件流 → JSON → zstd(level 3) → AES-128-CBC（PCG 混合播种的随机 16 字节 IV；fakelua crypto 绑定当前仅开放 AES-128，key 必须 16 字节）→ 外层信封 `{magic,id,ts,reason,iv,crc32(密文),body=base64}` 原子落盘（`.tmp`+rename），文件名含完整 uuid。校验链 base64→CRC32→AES→zstd→magic/version→内外 id 一致，篡改一个字节即在 CRC32 阶段被检出；`POST /api/admin/backup` 支持 create/list/inspect/restore/delete，id 接受完整 uuid、8 位短 id 或文件名，拒绝 `/`、`\`、`..`；restore 仅回写 MOTD（不覆盖运行态）；超 `keep` 份自动剪枝（list 按 ts 数值排序，同秒备份以文件名字节序 tiebreak——fakelua 的关系运算符对字符串按算术处理，字符串参与 `>` 会抛 arithmetic 错误，不能依赖 Lua 原生字符串字典序）
- [x] **文件日志落盘（`log.set_file/set_level`）**：`log` 配置段（path/level trace..error，缺省 `data/logs/server.log`/info），审计与备份事件同步写文件；`GET /api/admin/logs?token=&lines=` 用 `file:seek` 只读尾部 64KB（最多 500 行）
- [x] **脱敏配置三格式导出（`toml.encode`/`ini.encode`）**：`GET /api/admin/config?format=json|toml|ini`，递归将键名含 password/secret/token/aes_key 的值打码 `***`；json 导全量、toml/ini 导固定段的标量两层（text/plain），非法 format 400
- [x] **健壮性加固**：HTTP C++ 回调入口 `on_request` 用 pcall 兜底，任何 handler 内部异常（fakelua 对跨包调用参数数量/类型严格检查）只回 500，不再穿透主循环杀进程；audit/backup 注册进热更编排（stateful，NativeObject 连接与配置随快照迁移），热更动作本身也写审计链
- [x] **CI 与测试**：新增 3 个 E2E（test_audit 用 sqlite3 CLI 注入伪造行验证检出后删除自愈；test_backup 覆盖 create/inspect/restore/MOTD 回滚/字节篡改/CRC32/delete/穿越/鉴权；test_config_export 覆盖三格式打码与 400/403），双平台 CI 阶段一扩到 23 个用例

### Phase 19 — 运维控制台深化（健康探针 / 在线玩家管控 / 定时备份 / 审计 CSV）

- [x] **免鉴权健康探针（`GET /api/health`）**：进程存活与就绪巡检入口，返回 uptime、online/bots、`components` 子系统布尔状态（ledger/audit/backup/redis）、`db_mode`（memory/mysql）与连通性、最近备份时间戳；只暴露布尔与计数，无任何敏感信息，可直接接 K8s liveness/readiness
- [x] **在线玩家管控（`POST /api/admin/players`）**：`list` 返回在线清单（pid/昵称/gold/坐标/细胞数/connid/是否机器人）；`kick` 按数字 pid 或精确昵称下线，error 帧携带管理员自定义原因，沿用「本帧通知、下一帧断开」的两阶段 WS 关闭模式（机器人无连接返回 400，玩家不存在 404）；`say` 发送全服系统公告（固定 `[系统]` 发送者、`system:true` 标记，仍走 UTF-8 校验与按字符限长，入聊天历史与跨服事件总线）；`save` 立即落盘全部在线金币；全部动作写审计链
- [x] **定时加密备份（`backup.interval_s`）**：配置初始周期（0=关闭，1..86400 秒），主循环每秒 `Backup.pop_due()` 到期触发 `create("scheduled","scheduler")` 并自动顺延，错过多个周期只补一次避免备份风暴；`POST /api/admin/backup` 新增 `schedule`（运行时动态调整并重置倒计时，非法值 400）与 `status`（enabled/interval_s/next_in_s/last_ts/last_name）；调度状态与最近备份信息随热更快照迁移
- [x] **审计 CSV 导出**：`GET /api/audit?format=csv` 用 `csv.encode` 导出 id/ts/actor/action/target/detail，detail 中的逗号/引号/换行自动转义
- [x] **CI 与测试**：新增 test_admin_ops 一个 E2E 全覆盖上述能力（含 WS 侧验证公告实发与踢人断链、2 秒动态定时备份观测后关调度并清理产物）；test_backup 的篡改/复原断言改为有界轮询，规避 virtiofs/FUSE 共享卷同秒重写同尺寸文件时秒级页缓存导致的读旧竞态（不弱化最终必须检出 CRC32 的断言），双平台 CI 阶段一扩到 24 个用例

### Phase 20 — Windows 移植（MSYS2 MinGW，三平台 CI）

fakelua 上游 CMake 固定使用 GCC 参数（`-fPIC/-ggdb3` 等），不支持 MSVC；其官方 Windows 流水线走 MSYS2 MINGW64 + Ninja。本项目对齐该工具链，宿主与全部 Lua 业务代码无需分支即可在 Windows 运行：

- [x] **admin 白名单按平台选择 argv**：`process.run` 不经 shell，Windows 没有 shell 内建的 `echo.exe`；`admin.commands` 除全平台共用的字符串数组写法外，新增 `{unix: [...], windows: [...]}` 映射形式，平台判定用 `os.getenv("OS")=="Windows_NT"`；示例 `ping` 在 Windows 显式调 `cmd.exe /d /s /c "echo fakefish-pong"`，测试同时接受 `\n`/`\r\n`
- [x] **E2E 跨平台**：三个自起子服务器的用例（persist/redis/webhook）的二进制路径在 win32 下补 `fakefish.exe`；test_audit 经 PATH 上的 `sqlite3.exe` 注入伪造行（CI 用 mingw-w64 sqlite3 包）
- [x] **CI 新增 `test-windows`（windows-2022）**：choco MySQL + tporadowski Redis 服务；MSYS2 MINGW64 安装 gcc/ninja/cmake/ccache/openssl/lua/sqlite3；按上游方式构建安装 fakelua（Ninja，CPM/ccache 缓存）；检出后强制 LF 重检（避免 CRLF 进入 YAML 解析值）；同清单 24 个 E2E 全跑，就绪窗口 120s（上游 fakelua Windows 为 `-O0` 构建），进程树用 `taskkill /T` 回收

### Phase 21 — CI 收尾（E2E 清单单一真源 / 覆盖门禁 / 超时预算）

Phase 20 打通三平台后，CI 自身的维护性与时间预算成了主要风险：24 个用例的调用序列此前在三个 job 里各手写一份（外加 `package.json` 的 `test:all` 共四处），且 macOS job 实测已逼近超时上限。

- [x] **E2E 清单收敛为单一真源**：新增 `scripts/e2e-main.txt`（主阶段 22 个）与 `scripts/e2e-bots.txt`（机器人阶段 2 个），三个 job 统一用 `bash scripts/run_e2e_suite.sh <清单>` 执行。此前新增用例只要漏改任一平台，该用例就会在该平台**静默不跑**且 CI 仍显示全绿——这是最难发现的一类假通过。平台差异（二进制名 `fakefish.exe`、停服方式 `kill` / `taskkill //T`、就绪窗口 90s / 120s、`HOTFIX_TIMEOUT_MS`）仍保留在各 job 内，未做强行统一
- [x] **覆盖门禁 `scripts/check_e2e_coverage.sh`**：双向校验「每个 `test_*.js` 都已登记进清单」与「清单不引用不存在的文件」，任一方向不一致即失败。三平台 CI 在 JavaScript 语法门禁后以秒级成本运行，本地可 `npm run check:e2e`
- [x] **超时预算按实测放宽**：run `38208038847` 实测 Ubuntu 14m17s / macOS 21m01s / Windows 19m16s。macOS 距原 30 分钟上限仅剩三成余量，与 Ubuntu 一并放宽到 45 分钟，避免 fakelua 缓存失效需现场编译时被误判超时；Windows 90 分钟维持不变

### Phase 22 — 游客登录（免注册直接进场，面向公网部署）

要把 demo 挂到公网让人点进来就能玩，注册这一步是最大的流失点。本阶段让访客无需任何输入即可进场，同时保证开放访问不会拖垮服务端。

- [x] **协议新增 `guest` 帧**：客户端不带任何身份信息，服务端按 `guest.prefix`（默认「游客」）+ 4 位随机数字生成昵称，撞号则换号重试（`is_guest` 标记）。`login_ok` 相应新增 `name` 字段——游客昵称只有服务端知道，前端必须以此为准而不是自己拼
- [x] **游客战绩保留**：游客账号照常写进 MySQL `accounts` 并进历史排行榜。凭证机制让「同一个人下次打开还是同一个游客」——服务端用 `guest.secret`（未配置则自动生成并持久化到 `data/.guest_secret`）签发 `token = sha256(secret .. ":" .. 昵称)`，前端存 `localStorage`，下次随 `guest` 帧带回；验签通过即复用同一账号，金币/最佳战绩/击杀数全部延续。凭证失效（清缓存、清库、换了密钥）一律静默降级为新游客，不把人卡住
- [x] **凭证不能冒用**：`token` 由服务端密钥签名，不知道密钥就无法凭昵称反推，伪造凭证只会拿到一个全新的游客。此外游客名即便验签通过也要再挡一次引号/反斜杠/分号，杜绝畸形昵称进入 SQL 字面量；游客账号的 `password_hash` 填的是随机不可猜值，杜绝他人用空密码冒用
- [x] **前端打开即玩**：新增免鉴权 `GET /api/guest` 暴露 `{enabled, auto_enter, prefix}`，前端据此决定自动以游客进场还是显示登录框；登录框先同步隐藏（避免自动进场时闪一下），`?login=1` 可唤出登录/注册。拿不到该接口（旧服务端）时回退到原有登录流程
- [x] **E2E `test_guest.js`**：覆盖进场成功、昵称前缀与唯一性、确实出现在世界快照、凭证复用回到同一账号（同名同 id 同金币）、伪造凭证拿不到别人身份、游客进历史榜、游客名不可被注册占用（`is_valid_username` 只接受 `[%w_]`，中文名天然被拒）
- [x] **Windows combat 超时预算（连带修复）**：游客用例在 Windows 上 10/10 全过（中文昵称没问题），红灯挂在 `test_combat.js`——Phase 1 的 15s 内 Hunter 只长到 `gold=115`（阈值 125），Phase 2 便全程停在 grow 模式、从不 strike，dist 稳定在 250 直到 30s 超时。Windows 上 fakelua 是 `-O0` 构建且走 gcc 子进程，吃豆发育明显慢于 Unix，固定预算本就临界。超时改由 `COMBAT_PHASE1_MS` / `COMBAT_PHASE2_MS` 给出（默认 15000/30000 不变，Windows 放宽到 30000/60000），判定逻辑不动；并把 `test_guest.js` 从 combat 之前移到活世界用例之后——游客会往世界注入真实玩家，不该排在时序敏感的用例前面
- [x] **历史榜被旧快照覆盖（连带修复，P1-4b）**：改版后 Ubuntu 红灯挂在「游客进历史榜」，榜上却连更早注册的账号也时有时无。抓 CI 的 `server.log` 才看清：`conn:query` 是异步的，而 fakelua 的连接池没有租约语义（query 后立刻 release，连接马上被 `update_gold`/登录 SELECT 复用），排行查询在连接上排队，**回调按完成顺序而非发起顺序返回**——同一秒的日志里 `[DB] Rank cache refreshed from MySQL` 条目数在 9/14/15/16/17 之间来回跳，先发起的旧快照晚到一步就把新榜覆盖回去。修法：排行刷新改**单飞**（同一时刻只允许一条在途，回调里清标记）+ **丢弃非预期回调**（标记已清说明是超时放弃的旧查询）+ 15s 在途超时回退内存数据。写入侧不受影响——`best_gold = GREATEST(...)`、`kills = kills + 1` 本就幂等/累加。`test_guest.js` 相应从「等一轮采样」改成有界轮询，并把「游客名不可注册」挪到轮询前（轮询期间不发客户端包会被 `kick_idle` 踢下线）

> **实现注意**：`begin_guest` 运行在 WS `recv` 回调上下文，按 P1-6 不能写模块级 local，因此昵称生成只用 PCG 随机流（`random.new` 的 NativeObject 内部状态）+ 撞号重试，**刻意不做自增序号**——那需要写模块级变量，在回调里会静默失效。

### Phase 23 — flua 生命周期与跨帧状态治理

服务端的全部跨帧状态收敛到 C++ 堆，帧循环改由宿主按 fakelua 官方 flua 入口驱动，让 frame arena 每帧都能重置。

- [x] **宿主驱动帧循环**：`host/main.cpp` 依次 `Call` → `Main.init` 一次、`Main.update` 每帧一次、`Main.fini` 一次；`update` 返回非 0 即退出。`Main.start` 相应拆成三段，`init` 只做一次性装配，帧间需要带走的状态在 `init` 末尾统一落库
- [x] **`server/store.lua`（新增）**：跨帧 / 跨回调共享状态的唯一入口。底层是 State 持有的全局 NativeObject（`new_global_obj`，幂等、按 key 共享），kv 落在 C++ 堆；结构化状态经 JSON 桥接编码成字符串存取（container 拒绝存 Lua table）。取值统一走字符串键，规避热更后 spec 访问器失效
- [x] **帧边界显式编排**：每个模块提供 `persist()` / `restore()`，由 `Main.persist_all()` / `Main.restore_all()` 逐个列出（fakelua 不能按字符串动态取跨包函数）。编排顺序有依赖——`World` 必须先于 `Bot` 恢复
- [x] **入库判据固化**：判据是**值的来源**而非声明位置（详见 §7.5）。编译期常量与数字 / 布尔标量留在文件级；运行期字符串（解码 / 拼接）与 table / 容器 / 对象句柄一律入库，NativeObject 存对象本体而非壳（连接池、deque、PCG 随机流）
- [x] **静态页目录跨帧失效（连带修复）**：`HttpStatic.web_dir` 在 `init` 里由配置赋值，是运行期字符串，跨帧后内容变垃圾，导致静态资源全 404（`/api/*` 走另一分支因而正常）。已在 `persist/restore` 中入库
- [x] **对外 API 与帧边界函数重名（连带修复）**：`Backup.restore(v, actor)` 是 http 侧通过 `CallByName` 调用的对外接口，被同名的 0 参帧边界函数静默覆盖，备份还原报 `expects 0 argument(s), got 2` 回 500。该模块的帧边界函数改称 `frame_persist` / `frame_restore`；加帧边界函数前需先 `git show HEAD:<file> | grep '^function \(persist\|restore\)('` 查重名
- [x] **MySQL 握手只在 update 帧推进**：连接池必须在 update 帧创建，并在创建的那一帧内循环 `runtime.tick()` 驱动到 `acquire` 成功（`DB.finish_connect()`，由主循环在 `runtime.tick()` 之后调用）——init 帧发起的异步握手跨帧后再也推不动，连接池对 `Connecting` 状态的连接不重连
- [x] **TCC 后端保持禁用**：事件回调用 `DispatchEvent` 按 `JIT_TCC` 优先派发，一旦 TCC 副本存在，回调就跑在另一份编译产物上，看不到主循环状态（依赖回调写状态的模块会静默失效）。host 内已写明原因并 `disable_jit[JIT_TCC]=true`
- [x] **入库自检**：临时在 `update` 里点名 85 个应有键，第 3 帧与第 1500 帧各查一次——两次缺失集合完全一致（均为功能未启用项：无 `data/motd.txt`、redis 关闭、webhook 未配 URL、定时备份 `interval_s: 0`），把这几项临时打开后缺失降到 3，反证不是漏入库
- [x] **墙钟任务改由 timer 心跳驱动**：踢空闲连接 / 落盘 / 指标推送 / 定时备份原先靠主循环累加 dt 触发，帧率一掉这些「每秒任务」就被整体拉长（有时限的用例会超时）。改由心跳按真实时间置位 `World.pop_sec_tick()` 驱动
- [x] **顶号让位的旧连接不再被误判为未登录空闲连接**：同账号新会话登录时旧连接会被解除 `conn_to_pid` 映射，此后它在 `get_idle_unauth_conns` 眼里等同于「只建连不登录」，会被 `kick_idle` 抢在 `flush_kicks` 之前断开，排队中的「账号已在别处登录」error 帧随连接一起丢失。让位时同步 `unmark_conn`
- [x] **MySQL 连不上时握手重试不再逐帧跑满**：`DB.finish_connect()` 的有界握手循环（100 次 `tick + acquire + sleep`）只在 `db.connected` 为真时跳过，MySQL 根本不存在时会每帧重跑，把帧率压到 ~0.5fps。现在给重试设 10 次预算，超预算后降级为每帧一次轻量探测
- [x] **慢帧告警**：心跳统计实测帧率，低于 5fps 时每秒打一条 `[Main] WARNING slow loop` —— 帧率是容量信号，这类「主循环被某个环节拖住」的问题在日志里能直接看见

> **实现注意**：`host/main.cpp` 里每帧一次顶层 Call 是整个方案的前提——fakelua 的 frame arena 只在顶层 Call 进入、重入计数归零时重置。资源占用实测见 §11。

### Phase 24 — 一局制玩法（缩圈到 0 / 吃鸡 / 自动开新局）

玩法从「无限复活 + 安全区循环重置」改为一局一局：一局内安全区连续收缩到 0，被吃光或被毒圈扣光金币即出局，最后存活者吃鸡，结算数秒后自动开下一局。

- [x] **局状态机（`World`）**：`match_id` / `state`(进行中|结算中) / `start_at` / `over_at` / `winner_id` / `peak_alive` 全部走 Store。结束条件三选一：本局真有过对手（峰值 ≥ 2）且存活 ≤ 1 → 最后存活者吃鸡；全员出局 → 收局（无胜者）；到 `match_duration_s` 未分胜负 → 存活者中金币最高者判胜。结算 `match_result_s` 秒后自动 `start_match()`
- [x] **淘汰制**：`eat_one_cell` 吃掉最后一个细胞不再原地复活，改为标记 `p.alive=false` 并清空细胞；圈伤把金币扣到 0 同样出局（否则圈缩到 0 后全员僵在最小半径上互相吃不掉，永远分不出胜负）。出局玩家不再落盘金币（避免把历史余额清成 0），也不再按空闲连接踢除
- [x] **缩圈改为按局进度连续收缩**：开局 `zone_wait_s` 秒后，半径按本局剩余比例线性收缩到 0（每秒平滑变小，客户端从快照即可跟随）。旧的分阶收缩 + 最小圈保持重置保留为 `match_enable=false` 时的分支
- [x] **协议与前端**：快照新增 `match` 字段（局号 / 状态 / 剩余秒数 / 存活数）；新增 `match_over`（胜者）与 `match_start`（新局）广播；`you_died` 带 `out=true` 表示出局。前端右上角常驻局状态、局末中央弹出结算面板、下一局倒计时
- [x] **测试策略**：一局制只在机器人阶段（bot_count=3）开启——主阶段是单人世界，既分不出胜负，也会被新局重置打断时序敏感的用例。新增 `test_match.js` 登记在 `e2e-bots.txt`

> **实现注意**：局开关与时长不要用文件级 `local` 承载。fakelua 把 `local x = true` 当编译期常量，按配置重赋值不生效（帧内读到的仍是声明初值）；数值标量跨帧的语义也不保险，故开关以 1/0、时长以数字统一存 Store，读取走 `match_on()` / `match_duration()` / `match_result()`。

### 里程碑验收

1. **M1**：空服启动 + 连上 MySQL / 内存降级 + WS 建立连接：**已通过**
2. **M2**：双客户端注册登录进场，实时移动与同步：**已通过**
3. **M3**：吃豆成长、大吃小吞噬结算、金币转移、小球复活、断线重登金币持久化：**已通过**
4. **M4**：浏览器访问 `http://127.0.0.1:8080` 开箱即玩：**已通过**
5. **M5**：机器人进场游走、历史排行跨会话持久化（MySQL）与内存降级排行：**已通过**
6. **M6**：HTTP JSON API 可查询排行/统计、空闲连接被超时踢出、击杀播报实时展示：**已通过**
7. **M7**：三种道具拾取生效与过期、护盾阻断吞噬、快照/事件同步、Bot 主动拾取：**已通过**
8. **M8**：timer 心跳驱动排行刷新与金币雨、奖励豆可拾取且不重生、事件横幅同步：**已通过**
9. **M9**：安全区周期性收缩与重置、圈外持续掉金币、快照/事件同步、Bot 主动向圈心规避：**已通过**
10. **M10**：细胞分裂弹出、部分吞噬、冷却后吸附合体、多细胞 HUD/排行榜/相机：**已通过**
11. **M11**：世界聊天收发、发言节流与限长、进场历史同步、聊天面板与快捷表情：**已通过**
12. **M12**：运行中热更脚本逻辑、不重启不断连、世界状态与机器人完整保留：**已通过**
13. **M13**：MySQL 重启后老账号可登录、战绩不丢；重复注册被拒；同账号互踢与畸形包防护生效：**已通过**（MySQL 用例以 CI 为准，本地无 MySQL 时 `test_persist.js` 自动 SKIP）
14. **M14**：长跑无残豆/布局可复现性问题；异常退出金币损失 ≤ 一个落盘周期；挂起连接与在途鉴权刷量被限流；NaN/Inf 移动包不污染世界：**已通过**（三平台 CI）
15. **M15**：浏览器端页面无 JS 错误、注册进场渲染正常、被踢展示具体原因；`get_rank` 任意入参均返回合法 1–20 条；CI 具备前端语法门禁且 fakelua 按上游 SHA 缓存：**已通过**（本地全量 E2E + 浏览器实测；三平台 CI 已通过，run `38208038847`）
16. **M16**：8 类 fakelua 原生能力全量接入并各配 E2E——event 事件总线解耦、sqlite 事件账本与 `/api/events`、`http.request` 出站 Webhook、`net.udp_server` 指标推送、crypto 随机盐口令（旧哈希透明迁移）、random PCG 多流（状态可热更回放）、utf8/url/csv、redis ZSET 镜像与跨服聊天（缺失自动降级/SKIP）：**已通过**（本地全量 E2E 16/16；三平台 CI 已通过，run `38208038847`）
17. **M17**：fakelua 剩余原生模块全部接入真实业务并各配 E2E——`compress` gzip 协商压缩（q 值/阈值/回退）、`protobuf` `/api/world.pbf` 二进制世界快照（手写 wire 解码器断言）、`container.deque` 有界内存事件流（热更不丢）、`io`+`os.rename` 原子公告（login_ok 下发/字符限长）、`process.run` token 鉴权白名单运维口、`serialize` 二进制/文本往返自检：**已通过**（本地全量 E2E + 三平台 CI 已通过，run `38208038847`）
18. **M18**：运维安全后台——`crypto.sha256`+sqlite 防篡改审计链（外部注入/改动 verify 必检出）、`compress.zstd`+AES-128-CBC+base64+CRC32+uuid+PCG 加密备份信封（字节级篡改检出、restore 回滚 MOTD、自动剪枝）、`log` 文件落盘与尾部拉取、`toml`/`ini` 脱敏配置导出；HTTP 入口异常兜底不杀进程、新模块支持热更：**本地 23/23 已通过；三平台 CI 已通过**（run `38208038847`）
19. **M19**：运维控制台深化——免鉴权 `/api/health` 就绪探针（子系统布尔状态）、在线玩家管控（list/kick 自定义原因两阶段断链/say 系统公告/save 立即落盘，全程审计）、`backup.interval_s` 定时自动备份（主循环秒级调度 + 运行时动态调周期/查状态、热更迁移）、审计 CSV 导出：**本地 24/24 已通过；三平台 CI 已通过**（run `38208038847`）
20. **M20**：Windows 移植——MSYS2 MINGW64 工具链（与 fakelua 上游一致，非 MSVC）构建宿主、24 个 E2E 全清单在 windows-2022 跑通，admin 白名单支持按平台 argv，三平台（Ubuntu/macOS/Windows）CI 并行：**已通过**（三平台 CI 并行，run `38208038847`：Ubuntu 14m17s / macOS 21m01s / Windows 19m16s 全绿）
21. **M21**：CI 收尾——24 个 E2E 的调用序列收敛为 `scripts/e2e-main.txt` / `e2e-bots.txt` 单一真源（三平台 CI 共用），`check_e2e_coverage.sh` 双向覆盖门禁防用例漏登，macOS / Ubuntu 超时预算 30 → 45 分钟：**已通过**（run `38589359869`：三平台各执行 24 个用例、main / bots 两个 suite 均 passed、覆盖门禁 OK；本地清单 22 + 2 = 24 与磁盘 `test_*.js` 数一致，`ci.yml` 三 job 各恰 2 次清单调用）
22. **M22**：游客登录（免注册即玩）——`guest` 协议帧 + 前端打开即以游客自动进场（`GET /api/guest` 驱动，`?login=1` 唤出登录框）+ 凭证机制让战绩延续（账号写 MySQL、进历史榜、`localStorage` 存凭证复用同一游客）：**已通过**（run `38666766807`：三平台各执行 25 个用例全绿、0 FAIL、main/bots 两个 suite 均 passed；Ubuntu 侧 `test_guest.js` 17/17，其中「游客进历史榜」在服务端重启后的 bots 阶段仍能从 MySQL 读出 `游客2567` / `游客9950` / `游客7679`，证明游客账号确实落库而非只活在内存）
23. **M23**：flua 生命周期与跨帧状态治理——宿主按 `init` / `update` / `fini` 驱动帧循环（每帧一次顶层 Call，frame arena 得以重置）、`store.lua` 作为跨帧状态唯一后端（NativeObject + JSON 桥接）、各模块 `persist` / `restore` 由主循环显式编排、入库判据按「值的来源」固化；资源实测见 §11：**已通过**（run `39002672539`：三平台各执行 23 + 2 个用例全绿、0 FAIL，main / bots 两个 suite 均 passed，本地 macOS 侧 85 个 Store 键在第 3 帧与第 1500 帧的缺失集合一致）。过程中修掉三个真 bug：墙钟任务改由 timer 心跳驱动（帧率不再拉伸踢人/落盘/缩圈的周期）、顶号让位的旧连接不再被当作未登录空闲连接抢先断开（否则「账号已在别处登录」通知会随连接一起丢失）、MySQL 连不上时握手重试不再逐帧跑满 100 次（该循环曾把无 MySQL 环境的帧率压到 ~0.5fps）

---

## 快速开始

### 1. 依赖准备

- **CMake** >= 3.20
- **C++23 编译器**：Linux/macOS 用 Clang / GCC；**Windows 用 MSYS2 MINGW64 的 MinGW GCC**（fakelua 的 CMake 使用 GCC 专有参数，不支持 MSVC，工具链与其官方 Windows 流水线一致）
- **fakelua** (系统安装于 `/usr/local`、Homebrew 前缀或 CMake 搜索路径，提供 `fakelua::fakelua` 目标)
- **Node.js** (可选，仅运行自动化测试脚本时需要 `npm install ws`)

Windows 本地构建在「MSYS2 MINGW64」终端中进行，先装依赖（SQLite CLI 仅 test_audit 需要）：

```bash
pacman -S --needed git make ninja curl \
  mingw-w64-x86_64-gcc mingw-w64-x86_64-cmake mingw-w64-x86_64-ccache \
  mingw-w64-x86_64-openssl mingw-w64-x86_64-lua mingw-w64-x86_64-sqlite3
```

### 2. 数据库配置（可选）

如需使用 MySQL 持久化，可通过 Docker 一键启动：
```bash
docker compose up -d
```
> 若不启动 MySQL，服务器会自动降级为内存存储模式（In-Memory Store），完全不影响本地试玩与验证！Windows 本地也可直接安装 MySQL/Redis（CI 用 Chocolatey MySQL 与 tporadowski Redis）。

> ⚠️ Phase 5 起 `accounts` 表新增 `best_gold` / `kills` / `deaths` 列。已有旧库需手动迁移：
> ```sql
> ALTER TABLE accounts ADD COLUMN best_gold BIGINT NOT NULL DEFAULT 0, ADD COLUMN kills INT NOT NULL DEFAULT 0, ADD COLUMN deaths INT NOT NULL DEFAULT 0;
> ```

### 3. 构建

```bash
# 1. 复制配置文件（Windows MSYS2 终端同样执行 cp）
cp config.example.yaml config.yaml

# 2. 编译（Linux/macOS）
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j
```

Windows（MSYS2 MINGW64 终端，Ninja + MinGW GCC；fakelua 同样用该工具链先安装到自定义前缀）：

```bash
cmake -S "$HOME/flua-src" -B "$HOME/flua-src/build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$HOME/flua-install" \
  -DFAKELUA_BUILD_TESTS=OFF -DFAKELUA_BUILD_BENCHMARKS=OFF
cmake --build "$HOME/flua-src/build" --target install
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PREFIX_PATH="$HOME/flua-install"
cmake --build build
```

### 4. 运行服务

```bash
./build/fakefish --config=config.yaml      # Windows 为 ./build/fakefish.exe
```

Windows 运行时需要让 `libfakelua.dll` 所在目录在 PATH 上（MINGW64 终端）：

```bash
export PATH="$HOME/flua-install/bin:$PATH"
./build/fakefish.exe --config=config.yaml
```

服务端会启动：
- HTTP 服务：`http://127.0.0.1:8080`（托管前端）
- WebSocket 服务：`ws://127.0.0.1:8081`（游戏通信）

### 5. 开始游玩

打开现代浏览器访问：
```
http://127.0.0.1:8080
```
- 默认（`guest.enabled` + `guest.auto_enter` 均为 true）**打开即以游客身份自动进场**，登录框不显示——适合直接部署到公网让人点进来就能玩。
- 想注册正式账号：访问 `http://127.0.0.1:8080/?login=1`，或断线后登录框上的「🎮 游客试玩」旁边走注册。
- 使用 **WASD** 或 **方向键** 控制金币球移动。
- 拾取场景中的小金币豆增加金币和体型，体型大于其他玩家时可将其吞噬！

> **游客的战绩是保留的**：游客账号会写进 `accounts` 表、进历史排行榜；服务端给每个游客签发一个凭证（`sha256(secret .. ":" .. 昵称)`），前端存在 `localStorage`，下次打开自动带回，**同一个人换次打开还是同一个游客，金币/最佳战绩/击杀数都延续**。换浏览器或清缓存会拿到新身份（旧身份仍在库里，只是找不回来）。
>
> 运维上要注意：开放访问后 `accounts` 表会随游客数持续增长，可用 `DELETE FROM accounts WHERE username LIKE '游客%' AND updated_at < DATE_SUB(NOW(), INTERVAL 30 DAY);` 之类定期清理。

### 6. 运行自动化测试

测试为端到端用例，需先启动服务器（见上一步）；`test_hotfix.js` 还要求 `config.yaml` 里配置 `hotfix_token: "test123"`。

```bash
npm install ws
npm test               # 跑全部用例（与 CI 清单一致；无 MySQL 时 test_persist 自动 SKIP）
npm run test:auth      # 也可单独运行某个套件
npm run check:e2e      # 校验 test_*.js 与 scripts/e2e-*.txt 清单双向一致
```

> 注意：除 `test_bots.js` / `test_match.js` / `test_persist.js` 外的用例按无机器人世界（`bot_count: 0`）设计，CI 会在该阶段后重启为 `bot_count: 3` 再跑机器人与持久化用例。
> 一局制（`match_enable`）只在机器人阶段打开：主阶段是单人世界，没有对手就分不出胜负，也会被新局重置打断时序敏感的用例；`test_match.js` 依赖有对手的世界，因此登记在机器人阶段清单里。

用例清单的唯一真源是 `scripts/e2e-main.txt`（主阶段 23 个）与 `scripts/e2e-bots.txt`（机器人阶段 3 个），三平台 CI 均通过 `scripts/run_e2e_suite.sh` 读取它们执行。**新增 `test_*.js` 时必须同时登记进对应清单**，否则该用例在 CI 里不会被执行——`npm run check:e2e`（CI 中同名步骤）会拦截这种情况。

---

## 许可与依赖

- 本仓库：[MIT License](LICENSE)
- 运行时与标准库：[esrrhs/fakelua](https://github.com/esrrhs/fakelua)

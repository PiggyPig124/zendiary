# ZenDiary：2026-09-18 十轮优化

目标：在现有版本上完成十轮有证据的检查、改进和验证。三个子代理使用 GPT-5.6 Luna / max；主代理负责设计取舍、数据保护、集成和发布。现有未提交修改全部保留。

持续约束：不推荐下一步任务、不要求排期；今天完成的待办留在原列表划线、可撤销；时间线紧凑卡片和时段线一致；不使用用户真实数据库测试；不发送测试通知或真实 AI 请求。不把旧截图或旧构建视作本轮交付证据。

## 十轮计划与状态

每轮依据上一轮结果调整具体修复，不为了数量制造功能。没有缺陷时记录实际覆盖证据。编号代表验收阶段，子代理可并行完成独立检查，但不能将一次测试重复计作多轮。

| 轮次 | 焦点 | 完成证据 | 状态 |
| --- | --- | --- | --- |
| 1 | 现状基线、真实缺口及捕捉可靠性 | 525 项基线，笔记失败原文保护修复，相关 12 项通过 | 完成 |
| 2 | 首轮发现修复与原文保护 | ten_note_handoff_test 2 项通过，记录非原子提交边界 | 完成 |
| 3 | 完成、撤销、周期成果可见性 | setter、持久化、fromJson、本地完成日期审查；与第6轮共用完成持久化用例，不重复计数 | 完成 |
| 4 | 今天、日、周、月日期一致性 | 月日期详情复用跨夜合并和区间标签，新增次日详情回归；定向11项通过 | 完成 |
| 5 | 时间线可读性与交互 | 主代理重跑图像用例并查看 1100/390px 1.6 倍字体图；子代理 45 项定向检查 | 完成 |
| 6 | 提醒生命周期 | ten-r6-reminder-lifecycle.log，45 项通过 | 完成 |
| 7 | 重复与时间边界交叉审查 | 日期边界28项、月度6项、重复窗口2项；合计36项 | 完成 |
| 8 | 备份、恢复、存储失败 | 隔离套件15项通过，其中12项直接覆盖导入/保留/迁移 | 完成 |
| 9 | 完整日常流程和界面复查 | update-flow-ui.log，29项；含聊天草稿导航、捕捉交接、布局及新渲染图 | 完成 |
| 10 | 最终审计与可交付构建 | 529项全量测试、分析无问题、最终构建/安装/ZIP一致性及数据校验 | 完成 |

## 实施记录

以当前文件和新运行结果为准逐轮补齐。上一阶段 525 项测试是历史记录，本轮重新建立基线。

### 第1轮进行记录

- 新运行基线：525 项通过，tmp/ten-rounds-baseline.log。
- 主代理隔离数据库复现捕捉转笔记失败后原文从收件箱消失：关闭 note box，模型由本地回环测试服务器返回 note，断言期望 draft、实际 note。失败证据 tmp/ten-r1-note-failure-probe.log。
- 已修复写入顺序：新增 addNotePersisted，仅在持久化成功后发布笔记状态；捕捉路径等待笔记成功，再等待删除原记录。失败时原文仍是 draft。相关捕捉/重启测试通过，tmp/ten-r1-capture-tests.log。
- 聊天子代理审查：23 项定向测试及静态检查通过，未发现额外需要修复的草稿/会话/取消问题，未硬凑改动。
- 第2轮原文保护交叉检查已分派，重点验证成功迁移、失败保留与删除失败的边界；日程与提醒首轮审计仍在进行。

### 后续交叉检查

- 第2轮：成功转笔记后保留撤销所需原文、摘要和标签；笔记已落盘但源记录删除失败时，两份内容均可恢复。操作会抛错，可能保留重复副本，不能宣称跨 box 原子事务。新增隔离测试 2 项通过，日志 tmp/ten-r2-note-handoff.log。
- 第3轮：完成 setter 记录 completedAt，撤销清空，持久化读取保留日期；TodayListService 按本地完成日分类。未确认新缺陷，保留已完成待办同列划线行为。
- 第5轮：本次重跑截图并查看 tmp/ui-todo-only/rounds-current-1100.png、rounds-current-390.png。390px/1.6倍字体下长标题会截断，此处不宣称所有字号和任意长度均完整展开；时段端点仍可见。现有短事件和重叠几何测试通过。
- 第6轮：system_notification_snooze、reminder_rule_provider、todo_completion_persistence、custom_reminder_semantics 共45项。模拟适配器覆盖完成/归档/源时间变化后稍后提醒失效、重复任务下一轮保留等；不触发真实通知。
- 第7轮：reminder_timing_policy、today_missed_recurrence、week_overnight_regression 共28项；widget_test 定向6项月度和2项重复窗口。日志 tmp/ten-r7-date-boundary.log、tmp/ten-r7-monthly-boundary.log、tmp/ten-r7-recurrence-window.log。覆盖当前本地时区、短月夹取、提前量去重、skip/override/endCount；未验证 DST 时区。
- 第9轮：测试渲染使用虚拟数据；桌面/窄屏图用于检查当前线和时段端点，不能冒充安装窗口实拍。
- 第8轮：tmp/ten-r8-backup-import.log 15项通过；其中12项直接覆盖备份导入、自动备份保留和迁移，其余3项相邻捕捉/完成流程不重复计作本轮新增证据。格式损坏先拒绝仍不等于存储故障下跨分区事务保证。
- 第4轮修复结果：MonthView 日期详情改为 mergeTimelineCrossDayEvents 和 timelineIntervalLabel；月历格子的低密度设计保持。新增 ten_month_overnight_test 在 390px 点击次日日期，验证前一天 23:30 到当天 00:30 的事件及“前日 23:30–00:30”可见。与 timeline_view_test 合计11项通过。
- 用户本轮要求实际更新，已在安装前备份旧程序和五个数据文件，逐文件校验后替换程序并启动；详见 docs/update-20260918.md。代码审查发现月视图次日详情尚未合并跨夜事件，纳入第4轮修复后再次更新。

## 最终交付

十个验收阶段完成。实际生产改动集中在笔记持久化失败保护、月日期详情跨夜合并及起止标记，其余阶段依据复核结果保持既有行为，不以十轮为由硬凑十个功能。

最终529项全量测试通过、静态分析无问题、Windows release构建成功。新增3项回归测试包括2项笔记交接边界和1项月日期详情跨夜场景。日志 tmp/update-final-tests.log、tmp/update-final-analyze.log、tmp/update-final-build.log。

已按用户“更新”要求安装并重启，进程7036响应正常；安装版、构建与发布包 app.so SHA256一致。备份及逐文件数据保护证据见 [安装记录](update-20260918.md)。发布包 dist/ZenDiary-20260918-update.zip。

开源参考 [FlutterWeekView](https://github.com/Skyost/FlutterWeekView) 与 [Kalender](https://github.com/werner-scholtz/kalender)，用于检查当前时间、跨夜和视图一致性。本轮不新增第三方依赖。

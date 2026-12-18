# 2026-09-21：对话编辑与提醒时间

用户反馈工具结果的编辑键不好用，同时明确拒绝“当前安排／接下来”以及软件自行安排用餐时段。

## 改动

- 今日页移除整个当前/下一项卡片。原待办列表、今日已完成划线记录和时间线保留。
- 对话结果的待办/日程编辑直接打开实际编辑表单，不再绕到详情页再点第二个编辑按钮。复用既有日程编辑逻辑，保留重复实例的作用范围；保存后仍停留在对话。
- 已完成待办可以修改内容，保留完成状态及 completedAt。保存前重新取当前记录，避免用打开表单时的状态覆盖期间的变化。已删除记录不从聊天历史重建。
- 提醒时间与待办排期分开处理：AIChatService在执行工具前，针对带具体时刻的纯提醒请求，移除todo创建/更新参数中的scheduledAt与estimatedMinutes，提醒工具anchorTime保持不变。捕捉模型的todo结果增加reminderAt并接入现有独立提醒路径。明确安排/计划/调整排期的输入保留排期语义。系统提示同步说明此区别，但不作为唯一保护。

## 已确认的数据问题

界面中真实用户消息为“11：00提醒我吃饭”。工具结果把该待办 scheduledAt 写成了当天11点，estimatedMinutes 为空。TodayFocusService 用默认时长生成11:00–11:30的展示。11:30既非用户要求，也非存储的结束时间。

一次性数据修复只允许清空已观察到的同一ID、标题、原排期且没有估计时长的待办 scheduledAt。其余字段与其他待办逐项验证不变；提醒盒不写入。若条目已被用户修改，则拒绝覆盖。安装前备份全部五个数据盒与旧程序。

## 验证

聊天直接编辑、保存、取消、完成状态保留、历史已删除项禁用：7项通过（tmp/chat-edit-regression.log）。今日页回归含已有scheduledAt也不展示当前/接下来，子代理定向20项通过。一次性修复使用临时Hive库验证其他字段/记录保持及重复执行不再改动。

未使用真实AI调用或测试通知验证。用户按Esc中止过一次电脑检查，之后没有继续电脑操作；后续改动由代码和隔离测试验证。

## 最终交付

- 全量535项测试通过、flutter analyze无问题、Windows release构建成功。日志 tmp/20260921-final-tests.log、tmp/20260921-final-analyze.log、tmp/20260921-build.log。
- 已安装并重启，进程13088来自installed/ZenDiary/zendiary.exe且Responding=true。安装文件逐一与release校验，app.so SHA256为9C1BB64B3755646F64CB58392ACDF51759AEEC325BFC971E3EC36FFC481F20C9。
- 更新前备份 backups/before-update-20260921-101636。确实只清空被指出待办的scheduledAt，其他待办字段/记录逐项不变，其他四个Hive盒文件哈希不变，提醒文件未修改。结果 tmp/chat-fix-install-result.json、tmp/meal-schedule-correction.log。
- 发布包 dist/ZenDiary-20260921-chat-edit.zip，SHA256为5285A5B454D9A1639EFF5CAA1F26A00B4009FE9D1DCF50302602F6D342F7E867。
- 新提醒护栏针对已复现的纯提醒todo参数，不宣称能穷尽任意自然语言。电脑窗口中的鼠标点击复现曾被用户Esc中止，最终编辑路径采用真实Widget交互回归验证，不将进程响应检查称作最终窗口点击实测。

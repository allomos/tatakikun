**目标**
优化手机版（Android、iOS）候选栏中“单字”按钮选中时的尺寸与外观，消除当前选中态过高过胖、带突兀阴影的问题，使其与各自平台的键盘候选栏风格协调一致。

**验收**
- Android 候选栏中“单字”按钮在选中时高度和宽度紧凑得体（不再撑满整行高度或显得过肥），视觉风格与候选栏、展开按钮及整体键盘协调，同时保持舒适的点击热区。
- iOS 候选栏中“单字”按钮选中时同样保持紧凑比例，与 iOS 键盘候选栏风格一致，不过高过胖。
- 选中与未选中状态区分清晰，浅色/深色模式下均美观可读；两端构建及现有自动化测试通过。

**备注**
- 关联前置任务：A04-mule860。
- 参考实现位置：Android 在 `android/app/src/main/java/com/tatakikun/android/KeyboardView.kt`（当前 `ToggleButton` 尺寸为 `dp(56) x dp(44)`，选中时铺满高度且较臃肿）；iOS 在 `iOS/Keyboard/CandidateViews.swift`（`showSingleCharacter`）。
- 视觉样式细节由执行时自行决定并通过 `alm ai-decided` 记录，无需额外停下询问。

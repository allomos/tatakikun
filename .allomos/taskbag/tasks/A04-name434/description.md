**Outcome.** 在深色终端/编辑器等深色窗口上方弹出 Mac 候选面板时，所有候选词（包括不完全匹配及展开网格中的候选词）、序号、语言标签以及顶部输入串与操作提示（如 `↑ 收起 Esc`）都具备清晰可读的对比度，不再出现灰底灰字看不清的问题；在浅色背景和系统浅色/深色外观下同样清晰可读。

**Done means.** 在系统浅色与深色外观及深色窗口背景上分别验证候选面板（收起与展开多行状态、含不完全匹配候选词）的文字对比度；通过 `PanelContentView.snapshot` 截图与 `swift test` 检查，并在本机实际输入验证。

**Notes.** 问题定位在 `Sources/Tatakikun/CandidatePanel.swift`：`CandidatePanel` 使用半透明的 `NSVisualEffectView`（`material = .popover`、`state = .active`），叠加在深色窗口上时面板背景会混合成中灰色；同时 `CandidateView` 对不完全匹配候选词（`cell.partial`）、序号与顶部提示使用了 `secondaryLabelColor`，语言标签使用了 `tertiaryLabelColor`，导致展开网格中的候选词灰底灰字几乎看不清。具体配色、材质与不透明度方案属于外观细节，由实现者决定并通过 `alm ai-decided` 记录。

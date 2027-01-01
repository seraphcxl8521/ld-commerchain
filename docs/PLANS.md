# Plans（执行计划规范）

> 职责：定义执行计划的目录职责、命名规范、状态流转、模板与归档规则。

## 1. 目录与职责

| 路径 | 用途 |
| --- | --- |
| `docs/exec-plans/active/` | 正在执行或暂时阻塞的计划 |
| `docs/exec-plans/completed/` | 已完成并验证过的计划，保留结果与验证证据 |
| `docs/exec-plans/tech-debt-tracker.md` | 已知但暂缓处理的技术债台账 |

> 当前无进行中的执行计划；`active/` 与 `completed/` 通过 `.gitkeep` 保留在 Git 中。

## 2. 命名与流转
- 文件名统一使用 `YYYY-MM-DD-<short-slug>.md`（例如 `2027-01-02-project-skeleton-init.md`）。
- 新建计划放入 `active/`，状态为 `Active` 或 `Blocked`。
- 计划完成前必须运行对应验证命令并补齐结果、实测证据与遗留项；完成后移动至 `completed/`，禁止直接删除。
- 暂缓事项一律登记到 [tech-debt-tracker.md](exec-plans/tech-debt-tracker.md)。

## 3. 计划模板

```markdown
# <Title>

- 状态：Active | Blocked | Completed | Superseded
- 开始日期：YYYY-MM-DD
- 关联规格 / 设计 / Issue：

## 目标
## 范围与非目标
## 步骤
- [ ] 步骤一
- [ ] 步骤二
## 验证
- 命令或检查：
- 预期结果：
## 结果（完成时填写）
- 实际结果：
- 验证证据：
- 遗留技术债：
```

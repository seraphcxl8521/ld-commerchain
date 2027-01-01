# Tech Debt Tracker（技术债台账）

> 职责：记录已知但暂缓处理的技术债、影响范围、当前状态与清偿条件。解决后补充验证证据并更新状态为 `Closed`。

| ID | 标题 | 状态 | 影响范围 | 计划清偿时机 |
| --- | --- | --- | --- | --- |
| TD-001 | 后端 14 模块 Maven 骨架与静态架构守卫测试尚未初始化 | Open | 全仓库工程门禁 | Phase 1 工程骨架初始化计划 |
| TD-002 | `scripts/generate-db-schema.mjs` 与 `make verify` 一键验证入口尚未落地 | Open | `docs/generated/db-schema.md` 自动生成与 CI 门禁 | Phase 1 工程骨架初始化计划 |
| TD-003 | `docs/sql/V1__init_schema_draft.sql` 尚未迁入 `cc-app` Flyway 路径并通过真实 MySQL 8.0 启动校验 | Open | 数据库迁移基线 | Phase 1 工程骨架初始化计划 |

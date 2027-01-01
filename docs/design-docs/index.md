# Design Docs Index

> 职责：索引 `ld-commerchain` 全部架构决策（ADR）与专题设计文档。新增设计文档时必须同步更新本索引。

## 文档清单

| 编号 / 文件 | 主题 | 状态 | 摘要 |
| --- | --- | --- | --- |
| [core-beliefs.md](core-beliefs.md) | 长期设计信念与工程红线 | Approved | 行业中性、模块化单体、9 条建表红线、确定性分摊与 Fail-Closed 权限 |
| [../architecture-and-mvp-design.md](../architecture-and-mvp-design.md) | 通用业务架构与 MVP 设计 | Approved | 融合三仓基因的 14 模块设计、获客/公海/仲裁/赛马、双轨交易与分润结算 |
| [database-schema-design.md](database-schema-design.md) | 53 表数据库设计基线与 ER 图 | Approved | 12 域 53 表（52 业务表 + `shedlock`）、权限归属、9 条硬约束与二期预留 |
| [../sql/V1__init_schema_draft.sql](../sql/V1__init_schema_draft.sql) | Flyway V1 压平 DDL 草案 | Draft | 可直接执行的 MySQL 8.0 物理 DDL 草案（初始化后端工程后迁入 `cc-app`） |

## 维护规则

- 状态取值：`Draft` / `Approved` / `Superseded`。
- 架构级取舍统一采用编号文件（如 `001-<slug>.md`）沉淀在本目录，并同步在 `ARCHITECTURE.md` 保留结论摘要与链接。

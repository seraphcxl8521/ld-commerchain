# Quality Score（质量基线与实测验证记录）

> 职责：只记录真实执行过的验证命令与实测结果；未搭建或未执行的项一律如实标为 `Not measured`。

## 当前质量状态（基线日期：2027-01-01）

| 检查项 | 状态 | 说明与证据 |
| --- | --- | --- |
| DDL 静态约束校验（`docs/sql/V1__init_schema_draft.sql`） | **Passing** | 2027-01-01 实测：`Total tables: 53`（52 业务表 + `shedlock`）、`Has FOREIGN KEY: False`、`Has AUTO_INCREMENT: False`、`Tables missing COMMENT: []`、11 项防坑加固字段全部存在 |
| 后端单测与静态架构守卫（`make verify-backend`） | `Not measured` | 后端 14 模块工程骨架尚未初始化 |
| 真实 MySQL 8.0 + Redis 7 集成测试（`make verify-integration`） | `Not measured` | 后端工程与 Docker 测试底座尚未初始化 |
| 双端前端类型检查与构建（`make verify-frontend`） | `Not measured` | `frontend-admin` 与 `frontend-mobile` 尚未初始化 |
| Schema 自动生成无漂移校验（`make generate-db-schema`） | `Not measured` | `scripts/generate-db-schema.mjs` 尚未初始化 |
| 端到端浏览器回归（E2E） | `Not measured` | 待 MVP 业务切片落地后补充 |

## 目标门禁基线（工程初始化后强制启用）
- `make verify` 一键串联：Schema 生成校验 + 后端编译与静态架构守卫（禁循环依赖、禁跨模块查表、禁 `${...}`、禁非白名单 `JdbcTemplate`）+ 双端前端类型检查与构建。
- 集成测试严禁使用 H2，统一运行在隔离的 Docker MySQL 8.0 + Redis 7 环境。

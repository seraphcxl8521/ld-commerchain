# AGENTS.md

本文件是 `ld-commerchain` 的仓库级工作约定和知识入口。查询项目知识时，先按下面的结构定位资料，再读取对应文档；不要只凭仓库名、文件名或经验猜测。

## 当前状态

- 基线日期：2027-01-01
- 产品定位：全行业通用的**多租户分销、营销与进销存 ERP 一体化 SaaS 平台**（行业中性设计，通过租户策略配置适配商贸批发、离散制造/设备、特种装备与生态配件等商业形态）。
- 技术栈基线（对齐 `ld-distro-dms`、`ld-car-dealership-erp` 与 `cxl-ecom-erp` 既有工程标准）：
  - 后端：Java 21 (LTS) + Spring Boot 3.5 + Maven 多模块单体（Phase 1 14 模块）+ MySQL 8.0 + MyBatis-Plus 3.5 + Flyway + Sa-Token + Redisson + ShedLock
  - PC 管理端（`frontend-admin`）：Vue 3 + TypeScript + Vite + Pinia + Element Plus + pnpm
  - 移动端 / 小程序（`frontend-mobile`）：uni-app CLI（Vue 3 + TypeScript）+ Wot Design Uni（一套代码编译微信小程序 + H5 兜底页，小程序采用“一端多视角”）
- 当前阶段：**架构与数据库基线已定稿，尚未初始化业务源码与构建门禁（未上线，V1 迁移保持单一压平基线；一旦发布生产，严禁修改任何已发布迁移脚本，一律追加 `V2+`）**。
- 已完成文档基线：
  - 系统架构权威文档：[ARCHITECTURE.md](ARCHITECTURE.md)
  - 领域核心术语表：[GLOSSARY.md](GLOSSARY.md)
  - 通用业务架构与 MVP 设计：[docs/architecture-and-mvp-design.md](docs/architecture-and-mvp-design.md)
  - 数据库 53 表设计基线与 ER 图：[docs/design-docs/database-schema-design.md](docs/design-docs/database-schema-design.md)
  - 物理 DDL 草案（52 张业务表 + 1 张 `shedlock` 框架表，已通过静态约束检查）：[docs/sql/V1__init_schema_draft.sql](docs/sql/V1__init_schema_draft.sql)

## 查询知识时的资料入口

```text
AGENTS.md
ARCHITECTURE.md
GLOSSARY.md
README.md
docs/
├── architecture-and-mvp-design.md     # 通用业务架构、业务闭环、租户配置示例与分期规划
├── design-docs/
│   └── database-schema-design.md      # 53 表分域清单、建表红线与 ER 逻辑视图
└── sql/
    └── V1__init_schema_draft.sql      # Flyway V1 压平 DDL 草案（建工程后迁入 cc-app）
```

> 随着工程骨架初始化，将按既有双仓规范逐步补齐 `docs/design-docs/index.md`、`docs/product-specs/`、`docs/exec-plans/`、`docs/generated/db-schema.md`、`docs/SECURITY.md`、`docs/RELIABILITY.md`、`docs/QUALITY_SCORE.md` 与 `Makefile`。

### 按问题定位文档

| 要查询的内容 | 首要入口 | 使用说明 |
| --- | --- | --- |
| 全局约定、当前阶段与资料地图 | [AGENTS.md](AGENTS.md) | 先读本文件，再进入具体文档 |
| 领域核心术语定义与禁用同义词 | [GLOSSARY.md](GLOSSARY.md) | 统一命名，禁止在代码与文档中混用近义词 |
| 系统架构、模块边界、依赖与数据隔离 | [ARCHITECTURE.md](ARCHITECTURE.md) | 14 模块边界、五通道 API、Outbox 契约与演进拓扑 |
| 详细业务闭环、规则细则与行业适配 | [docs/architecture-and-mvp-design.md](docs/architecture-and-mvp-design.md) | 获客/公海/仲裁/排他与赛马、双轨交易与分润结算细则 |
| 数据库表清单、权限归属与 ER 关系 | [docs/design-docs/database-schema-design.md](docs/design-docs/database-schema-design.md) | 53 表结构总览与 9 条建表红线 |
| 物理表结构、字段类型、注释与索引 | [docs/sql/V1__init_schema_draft.sql](docs/sql/V1__init_schema_draft.sql) | 唯一物理 DDL 真相源（建工程前） |

## 查询与工程红线

1. **先查权威文档，不凭经验假设。** 严格区分“已定稿目标设计”和“已实现源码”；当前仓库尚无业务源码，不得在文档中伪造已运行的测试或部署结果。
2. **严守通用 SaaS 边界。** 内核模块、表名、字段名与核心状态机必须保持**行业中性**，禁止把单一客户或单一行业概念（如车商、整车、VIN、植保等）写死在主干模型中；行业差异一律通过租户策略配置、业务线标签或 Phase 2 可插拔扩展实现。
3. **模块边界与持久层红线。** 严禁循环依赖；严禁跨模块直查或修改对方数据库表；跨模块状态流转统一走 MySQL 本地 Outbox（`cmn_outbox_event` + `cmn_event_consume_log` 消费幂等）；所有 SQL 100% 参数化，严禁拼接或使用 `${...}`；严禁在数据库事务内发起同步外部 HTTP 请求。
4. **数据库 9 条硬约束。** 0 物理外键、0 自增主键（全雪花 `BIGINT`）、全表全列中文 `COMMENT`、金额统一 `BIGINT *_cents`（分）、时间统一 `DATETIME(3)`（`Asia/Shanghai`）、软删统一 `deleted_at + delete_token`、敏感手机号三列存储（`*_encrypted`/`*_hash`/`*_masked`）、核心状态机表必带 `version` 乐观锁、财务流水与账本写入校验 `biz_occurred_at > accounting_lock_date`。
5. **金额分摊确定性。** 组合商品拆解与整单优惠分摊统一使用公共 `MoneyAllocator`（一次性总额分摊用最大余数法，同单行分批处理用累计倒挤法），必须通过总和守恒断言，严禁业务层手写临时四舍五入。
6. **数据权限 Fail-Closed。** 所有租户业务表必须在数据权限注册表登记；共享大客户与赛马项目下，`crm_follow_up` 与参与方报价强制按 `partner_id` 隔离。
7. **安全与隐私底线。** 文档、日志与示例中严禁出现真实密钥、Token、密码、`.env` 值或明文 PII；明文手机号读取必须走独立授权接口并记录 `cmn_audit_log(action='SENSITIVE_READ')`。
8. **单真相源维护。** 架构、表结构或业务规则变更时，在同一次提交中同步更新 `ARCHITECTURE.md`、`GLOSSARY.md` 与 `docs/` 对应文档，避免复制粘贴导致漂移。

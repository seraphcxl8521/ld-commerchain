# AGENTS.md

本文件是 `ld-commerchain` 的仓库级工作约定和知识入口。查询项目知识时，先按下面的结构定位资料，再读取对应文档；不要只凭仓库名、文件名或经验猜测。

## 当前状态

- 基线日期：2027-01-01
- 产品定位：全行业通用的**多租户分销、营销与进销存 ERP 一体化 SaaS 平台**（行业中性设计，通过租户策略配置适配商贸批发、离散制造/设备、特种装备与生态配件等商业形态）。
- 技术栈基线（对齐 `ld-distro-dms`、`ld-car-dealership-erp` 与 `cxl-ecom-erp` 既有工程标准）：
  - 后端：Java 21 (LTS) + Spring Boot 3.5 + Maven 多模块单体（Phase 1 14 模块）+ MySQL 8.0 + MyBatis-Plus 3.5 + Flyway + Sa-Token + Redisson + ShedLock
  - PC 管理端（`frontend-admin`）：Vue 3 + TypeScript + Vite + Pinia + Element Plus + pnpm
  - 移动端 / 小程序（`frontend-mobile`）：uni-app CLI（Vue 3 + TypeScript）+ Wot Design Uni（一套代码编译微信小程序 + H5 兜底页，小程序采用“一端多视角”）
- 当前阶段：**文档与 53 表数据库基线已定稿，按 Harness Engineering 规范建齐知识目录，尚未初始化业务源码与构建门禁（未上线，V1 迁移保持单一压平基线；一旦发布生产，严禁修改任何已发布迁移脚本，一律追加 `V2+`）**。
- 本仓库资料按 Harness 风格维护；仍标注“Draft / 待确认 / Not measured”的内容不代表已批准需求或已验证实现事实。

## 查询知识时的资料入口

查询任何项目知识时，统一到以下目录结构中定位权威文档：

```text
AGENTS.md
ARCHITECTURE.md
GLOSSARY.md
docs/
├── design-docs/
│   ├── index.md
│   ├── core-beliefs.md
│   └── database-schema-design.md
├── exec-plans/
│   ├── active/
│   ├── completed/
│   └── tech-debt-tracker.md
├── generated/
│   └── db-schema.md
├── product-specs/
│   ├── index.md
│   └── new-user-onboarding.md
├── references/
│   ├── design-system-reference-llms.txt
│   ├── nixpacks-llms.txt
│   └── uv-llms.txt
├── sql/
│   └── V1__init_schema_draft.sql
├── architecture-and-mvp-design.md
├── DESIGN.md
├── FRONTEND.md
├── PLANS.md
├── PRODUCT_SENSE.md
├── QUALITY_SCORE.md
├── RELIABILITY.md
└── SECURITY.md
```

`docs/exec-plans/active/` 和 `docs/exec-plans/completed/` 通过 `.gitkeep` 保留在 Git 中；新增计划文件后目录仍需保留。

### 按问题定位文档

| 要查询的内容 | 首要入口 | 使用说明 |
| --- | --- | --- |
| 全局约定、当前阶段与资料地图 | [AGENTS.md](AGENTS.md) | 先读本文件，再进入具体文档 |
| 领域核心术语定义与禁用同义词 | [GLOSSARY.md](GLOSSARY.md) | 统一业务语言与代码命名，禁止混用近义词 |
| 系统架构、14 模块边界、依赖与数据隔离 | [ARCHITECTURE.md](ARCHITECTURE.md) | 模块职责、五通道 API、Outbox 契约与演进拓扑 |
| 设计决策索引 | [docs/design-docs/index.md](docs/design-docs/index.md) | 先查索引，再读对应设计文档 |
| 长期设计信念与取舍原则 | [docs/design-docs/core-beliefs.md](docs/design-docs/core-beliefs.md) | 跨版本不变的工程原则，不替代具体 ADR |
| 详细业务闭环、规则细则与行业适配 | [docs/architecture-and-mvp-design.md](docs/architecture-and-mvp-design.md) | 获客/公海/仲裁/排他与赛马、双轨交易与分润结算 |
| 数据库 53 表清单、权限归属与 ER 图 | [docs/design-docs/database-schema-design.md](docs/design-docs/database-schema-design.md) | 12 域 53 表结构总览与 9 条建表硬约束 |
| 物理表结构、字段类型、注释与索引 | [docs/sql/V1__init_schema_draft.sql](docs/sql/V1__init_schema_draft.sql) | 建工程前的唯一物理 DDL 真相源 |
| 数据库结构自动生成快照 | [docs/generated/db-schema.md](docs/generated/db-schema.md) | 只读快照位置；建工程后由 `make generate-db-schema` 自动生成，不手改 |
| 当前执行计划与进度 | `docs/exec-plans/active/` | 只把其中的内容视为进行中的工作 |
| 已完成计划、结果与验证证据 | `docs/exec-plans/completed/` | 查历史决策与实测验收证据 |
| 技术债台账 | [docs/exec-plans/tech-debt-tracker.md](docs/exec-plans/tech-debt-tracker.md) | 查已知暂缓项、影响范围与清偿时机 |
| 产品需求总览 | [docs/product-specs/index.md](docs/product-specs/index.md) | 先看规格列表和审批状态 |
| 新租户/新用户引导需求 | [docs/product-specs/new-user-onboarding.md](docs/product-specs/new-user-onboarding.md) | 当前为 Draft（待确认） |
| 外部设计系统与工具参考 | `docs/references/` | Element Plus / Wot Design Uni 已采纳；`nixpacks`、`uv` 已标 `Not Adopted` |
| 视觉、交互与内容设计规范 | [docs/DESIGN.md](docs/DESIGN.md) | PC 管理端与统一小程序一端多视角交互基线 |
| 双端前端技术选型与通道约定 | [docs/FRONTEND.md](docs/FRONTEND.md) | `frontend-admin` / `frontend-mobile` 工程规范 |
| 执行计划写法、模板与归档规则 | [docs/PLANS.md](docs/PLANS.md) | 新建或归档执行计划前必读 |
| 产品判断、优先级与业务取舍 | [docs/PRODUCT_SENSE.md](docs/PRODUCT_SENSE.md) | 产品本质与 Phase 1 / Phase 2 优先级 |
| 质量基线、实测结果与缺口 | [docs/QUALITY_SCORE.md](docs/QUALITY_SCORE.md) | 只记实测结果，未测项如实标 `Not measured` |
| 部署、备份、Outbox 与可靠性基线 | [docs/RELIABILITY.md](docs/RELIABILITY.md) | 拓扑演进、ShedLock、Outbox 重试与备份恢复 |
| 安全、隐私、权限与审计红线 | [docs/SECURITY.md](docs/SECURITY.md) | 五通道鉴权、PII 三列存储、SQL 与导出安全红线 |

## 查询与工程红线

1. **先索引，后细节。** 查设计决策先看 `docs/design-docs/index.md`；查产品需求先看 `docs/product-specs/index.md`；查执行状态先看 `docs/exec-plans/active/`；严格区分已定稿设计与已实现源码，不伪造未执行的测试结果。
2. **严守通用 SaaS 边界。** 内核模块、表名、字段名与核心状态机必须保持**行业中性**，禁止把单一客户或单一行业概念写死在主干模型中；行业差异一律通过租户策略配置、业务线标签或 Phase 2 可插拔扩展实现。
3. **模块边界与持久层红线。** 严禁循环依赖；严禁跨模块直查或修改对方数据库表；跨模块状态流转统一走 MySQL 本地 Outbox（`cmn_outbox_event` + `cmn_event_consume_log` 消费幂等）；所有 SQL 100% 参数化，严禁拼接或使用 `${...}`；严禁在数据库事务内发起同步外部 HTTP 请求。
4. **数据库 9 条硬约束。** 0 物理外键、0 自增主键（全雪花 `BIGINT`）、全表全列中文 `COMMENT`、金额统一 `BIGINT *_cents`（分）、时间统一 `DATETIME(3)`（`Asia/Shanghai`）、软删统一 `deleted_at + delete_token`、敏感手机号三列存储（`*_encrypted`/`*_hash`/`*_masked`）、核心状态机表必带 `version` 乐观锁、财务流水与账本写入校验 `biz_occurred_at > accounting_lock_date`。
5. **金额分摊确定性。** 组合商品拆解与整单优惠分摊统一使用公共 `MoneyAllocator`（一次性总额分摊用最大余数法，同单行分批处理用累计倒挤法），必须通过总和守恒断言，严禁业务层手写临时四舍五入。
6. **数据权限 Fail-Closed。** 所有租户业务表必须在数据权限注册表登记；共享大客户与赛马项目下，`crm_follow_up` 与参与方报价强制按 `partner_id` 隔离。
7. **安全与隐私底线。** `docs/SECURITY.md` 优先于实现便利；文档、日志与示例中严禁出现真实密钥、Token、密码、`.env` 值或明文 PII；明文手机号读取必须走独立授权接口并记录 `cmn_audit_log(action='SENSITIVE_READ')`。
8. **单真相源维护。** 架构、表结构、安全或业务规则变更时，在同一次提交中同步更新对应权威文档，避免复制粘贴导致漂移。

## 常见任务的最短查阅路径

- **新功能或需求变更**：`docs/product-specs/index.md` → `docs/architecture-and-mvp-design.md` → `docs/design-docs/index.md` → `ARCHITECTURE.md` → `docs/SECURITY.md` → `docs/PLANS.md`。
- **数据库与单据改动**：`docs/design-docs/database-schema-design.md` → `docs/sql/V1__init_schema_draft.sql` → `docs/generated/db-schema.md` → `GLOSSARY.md`。
- **前端或交互改动**：`docs/DESIGN.md` → `docs/FRONTEND.md` → `docs/QUALITY_SCORE.md`。
- **部署、备份或稳定性改动**：`docs/RELIABILITY.md` → `docs/SECURITY.md` → `ARCHITECTURE.md`。

# Architecture

> 职责：记录 `ld-commerchain` 已确认的系统结构、模块边界、依赖方向、多租户隔离、数据归属与演进拓扑。
> 当前状态：通用架构与 53 表数据库基线已定稿（基线日期：2027-01-01），即将进入工程骨架与 MVP 实现阶段。完整业务闭环与行业适配示例见 [docs/architecture-and-mvp-design.md](docs/architecture-and-mvp-design.md)。

## 1. 系统上下文与定位

`ld-commerchain` 是一套**全行业通用的多租户分销、营销与进销存 ERP 一体化 SaaS 平台**，融合了 `ld-distro-dms`（多级渠道树、分润引擎、四桶账本）、`ld-car-dealership-erp`（平台运营、主数据、声明式审批、通用 CRM、出纳复核财务）与 `cxl-ecom-erp`（统一 SKU 组合装 1 层 BOM、确定性金额分摊、月结锁账）三大成熟工程基因。

- **多租户模型**：**1 个 `tenant_id` = 1 家品牌方 / 总部企业**。内部组织树（总部/大区/分公司/门店）、外部多级渠道伙伴（经销商/代理商）、推广方（KOL/KOC）与终端客户均挂在同一 `tenant_id` 下，支撑全局查重、公海流转、全国项目报备、多级分润与统一结算。
- **行业中性设计**：主干模型不绑定任何单一行业，通过租户策略配置同时支持**商贸/批发快单**、**高客单设备/制造项目制**及二者的混合型厂商。

## 2. 技术栈基线

| 层级 | 已确认选型 |
| --- | --- |
| **后端（模块化单体）** | Java 21 (LTS) + Spring Boot 3.5 + Maven 多模块 + MySQL 8.0 + MyBatis-Plus 3.5 + Flyway + MapStruct + Sa-Token + Redisson（单连接池）+ ShedLock JDBC |
| **PC 管理端（`frontend-admin`）** | Vue 3 + TypeScript + Vite + Pinia + Element Plus + pnpm（平台端与租户端双 axios 实例隔离） |
| **移动端 / 小程序（`frontend-mobile`）** | `uni-app CLI`（Vue 3 + TypeScript + Vite + Pinia）+ `Wot Design Uni`（一套代码编译微信小程序 + H5 兜底页） |
| **对象存储与部署** | S3 兼容私有桶（本地 MinIO / 生产阿里云 OSS STS 直传）；Docker Compose 单机/双 ECS 起步，平滑演进云托管 RDS / Redis / OSS |
| **测试与门禁** | 真实 Docker MySQL 8.0 + Redis 7 分层测试（禁用 H2）；静态架构守卫测试（禁止循环依赖与跨模块查表）；`make verify` 一键验证 + `make generate-db-schema` 自动生成 Schema 快照 |

## 3. 应用形态与模块边界（Modular Monolith）

### 3.1 Phase 1（MVP）后端 14 模块清单

| 层级 | 模块名 | 核心职责 | 数据归属（53 表见 [database-schema-design.md](docs/design-docs/database-schema-design.md)） |
| --- | --- | --- | --- |
| 底座 | `cc-common` | `Money`（分）、`MoneyAllocator`（最大余数法 / 累计倒挤法）、`TenantContext`、脱敏工具、统一异常、`BaseEntity`、Outbox 基础设施 | `cmn_outbox_event`、`cmn_event_consume_log`、`cmn_audit_log`、`shedlock` |
| 底座 | `cc-infra` | MyBatis-Plus 租户与声明式数据权限拦截器、Redisson 锁与限流、ShedLock、受控流式 UTF-8 BOM CSV 导出、审计切面、OSS/MinIO 客户端 | 无独立业务表 |
| 平台 | `cc-platform` | 租户开通初始化、租户启停、租户级业务策略配置（保护期、默认赛马/交易模式、解冻天数、月结锁账日）、平台审计 | `plt_tenant`、`plt_tenant_setting`、`plt_audit_log` |
| 权限 | `cc-iam` | 租户内部组织物化路径树、五通道 Sa-Token 鉴权（Web + 小程序一端多视角）、RBAC 与数据权限范围、`token_version` 秒级踢下线 | `iam_org`、`iam_user`、`iam_role`、`iam_user_role` |
| 审批 | `cc-approval` | 声明式多级审批引擎（归属仲裁、项目报备、破控价特价、退定退单、伙伴准入/清退、提现审批），经 Outbox 回调业务域 | `apr_rule`、`apr_instance`、`apr_task` |
| 主数据 | `cc-master` | `Brand → Category → SPU → SKU` 统一目录（单品/固定组合装/可选配方案/耗材均为 SKU 一等公民）、1 层 BOM 与选配规则、一物多码箱规、集团共享客户与联系人唯一主档、私有 OSS 文件登记 | `mst_brand`、`mst_category`、`mst_spu`、`mst_sku`、`mst_sku_barcode`、`mst_sku_bundle_item`、`mst_customer`、`mst_contact`、`mst_file_object` |
| 渠道 | `cc-prm` | 渠道伙伴与推广方（KOL）全生命周期管理、物化路径多级树（防环移线、清退下级上移 + `TerminationGuard` SPI）、一商一码全域溯源、线下活动与承接评价 | `prm_partner_level`、`prm_partner`、`prm_partner_move_log`、`prm_qr_code`、`prm_event` |
| 营销CRM | `cc-crm` | 二级渠道/活动归因、两级查重防撞单、公海池限量抢单与自动回收、冲突触达日志与仲裁、快慢双轨商机（项目粒度可配排他/赛马 + 参与者隔离）、非标兼容意向明细、统一跟进、协作人权限 | `crm_channel`、`crm_campaign`、`crm_lead`、`crm_touch_log`、`crm_dispute_ticket`、`crm_project`、`crm_project_item`、`crm_project_participant`、`crm_follow_up`、`crm_member`、`crm_pool_rule` |
| 订单 | `cc-order` | 报价与破控价锁价审批、双轨订单（全款直购 / 定金锁单对公核销）、建单展开组合商品父子行与 BOM 快照、锁单不可变归属/价格/规则快照、交付验收与逆向三态退单 | `ord_order`、`ord_order_item`、`ord_order_snapshot`、`ord_reverse_order` |
| 财务 | `cc-finance` | 微信定金/全款流水、财务手工登记多笔对公收款凭证与复核核销、触发微信原路退定金、月结锁账守卫 | `fin_payment_record` |
| 分润 | `cc-commission` | 双主体分润规则（渠道多级/极差佣金 + 推广方线索费）、Redis 规则整包缓存、类目/SKU 覆盖、叶子订单行粒度核算、逆向精准/占比冲正 | `com_rule`、`com_rule_override`、`com_record`、`com_reversal` |
| 结算 | `cc-settlement` | 四桶结算账户（冻结/可提现/提现中/待抵扣欠款）+ 乐观锁、Append-Only 幂等账本、验收 `T+N` 自动解冻与欠款优先抵扣、提现审批与月度对账单 | `set_account`、`set_ledger`、`set_withdrawal`、`set_statement` |
| 集成 | `cc-integration` | 外部防腐层（ACL）：微信支付/退款网关、小程序码生成、`/api/open/v1/**` 开放回调验签与幂等管道 | `int_callback_log` |
| 装配 | `cc-app` | Spring Boot 启动入口、Flyway `V1__init_schema.sql`、Outbox 派发器与桥接消费者、ShedLock 定时任务、生产安全校验 | 无独立业务表 |

### 3.2 Phase 2+ 预留可插拔扩展模块（MVP 不建模块）
- `cc-inventory`：多仓进销存（普通数量 / 批次效期 FEFO / 序列号一物一码）、库存预占防超卖、调拨/盘点/组装加工与拆单履约工单。
- `cc-aftersales`：通用多责任方售后工单、服务网点公示与可选设备物联状态轻展示插件。
- `cc-analytics`：CQRS 只读经营与财务分析域（`ana_*` 轻汇总表）。
- `cc-assistant` & `cc-agent`：接入 `cxl-ai-copilot-kit` 的薄适配层（L0 应用内帮助助手 + L1 外部 Agent MCP/OAuth 2.1 网关）。

### 3.3 跨模块依赖与协作硬约束

```mermaid
flowchart LR
    PRM["cc-prm"] --> IAM["cc-iam"]
    CRM["cc-crm"] --> MST["cc-master"]
    CRM --> PRM
    CRM --> APR["cc-approval"]
    ORD["cc-order"] --> MST
    ORD --> CRM
    ORD --> PRM
    FIN["cc-finance"] --> ORD
    FIN --> INT["cc-integration"]
    COM["cc-commission"] --> PRM
    SET["cc-settlement"] --> PRM
    SET --> APR

    ORD -. "Outbox: OrderLocked / OrderDelivered / OrderRefunded" .-> CRM
    ORD -. "Outbox: OrderLocked / OrderDelivered / OrderRefunded" .-> COM
    COM -. "Outbox: CommissionAccrued / CommissionSettled / CommissionReversed" .-> SET
    APR -. "Outbox: ApprovalDecided" .-> CRM
    APR -. "Outbox: ApprovalDecided" .-> ORD
    APR -. "Outbox: ApprovalDecided" .-> SET
```

- **严禁循环依赖，严禁跨模块直接访问对方数据库表或 Mapper。**
- **同步只读 / 快照查询**：通过目标模块暴露的 Java Facade / Query Port 接口调用。
- **跨模块状态推进**：统一通过 MySQL 本地事务事件表（`cmn_outbox_event`）异步投递，消费端按 `cmn_event_consume_log(tenant_id, consumer_group, event_key)` 强制幂等。
- **事务内禁外部 I/O**：严禁在 `@Transactional` 数据库事务内发起同步外部 HTTP 请求（如微信支付下单/退款）。

## 4. 五通道 API 隔离与两层数据权限

| 通道前缀 | 受众 | Sa-Token 通道 |
| --- | --- | --- |
| `/api/platform/**` | SaaS 平台超管 | `StpLogic("platform")` |
| `/api/tenant/**` | 租户总部 / 大区 / 分公司员工 | `StpLogic("tenant")` |
| `/api/partner/**` | 渠道伙伴员工 / 推广方（KOL） | `StpLogic("partner")` |
| `/api/mall/**` | 终端客户（小程序 + H5） | `StpLogic("customer")` |
| `/api/open/v1/**` | 外部支付 / 电商 / 回调系统 | HMAC 签名 + 防重放 + 幂等键 |

- **数据隔离两层模型**：第一层为声明式组织/伙伴范围过滤（`ALL_TENANT` / `ORG_SUBTREE` / `PARTNER_TREE` / `PARTNER` / `SELF`，未登记表 fail-closed）；第二层为记录级协作人权限（`crm_member`）。
- **共享大客与赛马隔离**：当 `mst_customer.ownership_mode = 'SHARED_KEY_ACCOUNT'` 或 `crm_project.compete_mode = 'RACING'` 时，渠道端查询 `crm_follow_up` 与 `crm_project_participant` 强制隔离至 `partner_id = current_partner_id`。

## 5. 数据底线、一致性与演进拓扑

- **数据库物理约束**：详见 [docs/design-docs/database-schema-design.md](docs/design-docs/database-schema-design.md)（0 物理外键、0 自增主键、全表中文注释、金额 `BIGINT *_cents`、时间 `DATETIME(3)`、软删 `deleted_at + delete_token`、手机号三列存储、状态机表强制 `version` 乐观锁、财务写操作校验 `biz_occurred_at > accounting_lock_date`）。
- **单据查询与受控导出**：所有列表类单据统一服务端分页与 `timeField/from/to/sortBy/sortDir` 白名单，导出走同步流式 UTF-8 BOM CSV（时间窗限制、行数预检、Redis 限流、防公式注入、PII 脱敏与双留痕审计）。
- **运行拓扑**：起步采用单机或双 ECS 全 Docker Compose（Nginx + Spring Boot + MySQL 8.0 + Redis 7 + MinIO），支持单槽 30 秒发布与回滚；随规模增长零业务代码改造平滑迁至托管 RDS / Redis / OSS。

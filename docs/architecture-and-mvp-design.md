# ld-commerchain 通用业务架构与 MVP 系统设计文档

> **文档状态**：通用 SaaS 融合基线版（彻底去行业化设计；吸收 `ld-distro-dms` 分销账务与 `ld-car-dealership-erp` ERP/财审/CRM/平台工程底座）  
> **适用范围**：`ld-commerchain` —— 面向全行业的**多租户分销、营销与进销存 ERP 一体化 SaaS 平台**

---

## 1. 产品定位与设计哲学

### 1.1 通用 SaaS 定位
`ld-commerchain` 是一套**行业中性的多租户商业链路 SaaS**，将 **渠道分销（PRM/DMS）+ 全域获客与销售（CRM/轻商城）+ 交易与履约（OMS/进销存 ERP）+ 财审与分润结算** 统一在同一套多租户底座上。

核心目标：用**一套通用内核 + 租户级策略配置**，同时覆盖两类主流商业形态（及二者的混合型厂商），**不在主干代码里写死任何单一行业逻辑**：
- **高频标品 / 商贸分销型**：标准 SKU、多级经销/代理、快速报价与在线直购、库存发货、月结/现结与多级分润。
- **高客单设备 / 制造 / 项目定制型**：选配方案或非标定制、总部获客赋能 + 经销商项目报备（排他/赛马）、线上定金锁单 + 线下对公打款核销、序列号资产追踪与售后维保。

### 1.2 融合两大既有工程资产（去行业化提炼）

| 来源资产 | 提炼后的通用能力 | 落入模块 |
| :--- | :--- | :--- |
| **`ld-distro-dms`**（多级分销 DMS） | 1. **多级伙伴网络**：入驻审核、等级与自动晋升、物化路径关系树、防环移线、清退下级自动上移 + `TerminationGuard` SPI。<br/>2. **分润引擎**：多级分佣 + 等级极差、SKU/类目覆盖、Redis 规则整包缓存、订单行粒度核算、正逆向精准/占比冲正。<br/>3. **四桶结算账本**：冻结 / 可提现 / 提现中冻结 / 待抵扣欠款 + Append-Only 流水账本 + 欠款优先抵扣 + 两阶段打款与超时查单。<br/>4. **开放回调 ACL**：`/api/open/v1/**` HMAC 验签 + 防重放 + 幂等管道。 | `cc-prm`<br/>`cc-commission`<br/>`cc-settlement`<br/>`cc-integration` |
| **`ld-car-dealership-erp`**（多租户 SaaS ERP） | 1. **SaaS 平台运营**：租户开通初始化、套餐配额、停启用、限时技术支持只读代登（`IMPERSONATED`）。<br/>2. **统一主数据**：`Brand → SPU → SKU` 目录 + 选配组合方案 + 控价红线 + 集团共享客户/联系人 + 私有 OSS `FileObjectFacade`。<br/>3. **声明式审批引擎**：通用多级审批（按角色/辖区/金额阈值），事件回调业务域。<br/>4. **通用 CRM 与快慢双轨**：二级渠道/活动 ROI（`CPL`/`CAC`）、查重防撞单、公海自动回收、快慢双轨（标品快单 vs 项目商机）、协作人 `crm_member`、复购/维保关怀。<br/>5. **业务财务与出纳复核**：线下对公转账凭证登记与复核、应收/应付、定金/尾款/原路退款、销项发票、会计期间守卫。<br/>6. **通用进销存/资产/售后/AI（Phase 2）**：多仓进销存（支持数量/批次/序列号一物一码三种维度）、调拨/盘点/加工组装工单、多责任方售后、CQRS 只读分析、`cxl-ai-copilot-kit`（L0 帮助助手 + L1 MCP 网关）。 | `cc-platform`<br/>`cc-master`<br/>`cc-approval`<br/>`cc-crm`<br/>`cc-finance`<br/>`cc-inventory`（二期）<br/>`cc-aftersales`（二期）<br/>`cc-analytics`（二期）<br/>`cc-assistant` / `cc-agent`（二期） |
| **渠道营销与双轨交易增强** | 1. **双费用主体**：推广方/KOL（线索费/投放结算）+ 经销商/代理商（成交佣金/返点）。<br/>2. **一商一码全域溯源**：每个渠道/推广方唯一带参二维码，会议签到、物料投放、社交转发自动静默首次归因。<br/>3. **归属冲突与仲裁**：命中保护期默认保留原归属 + 记录触达日志 + 在线仲裁审批。<br/>4. **项目粒度排他/赛马可配**：同一大客户下的项目商机可按项目独立配置 `EXCLUSIVE`（排他）或 `RACING`（多方赛马，先锁单赢单）。<br/>5. **双轨交易模式**：同系统支持「标品在线全款直购」与「大额商品线上定金锁单 → 财务登记对公凭证 → 原路退定/抵扣」。<br/>6. **轻入口一端多视角**：一个小程序按登录身份自动切换「终端客户 / 渠道伙伴 / 推广方 / 内部管理」视图。 | 贯穿 `cc-prm` / `cc-crm` / `cc-order` / `cc-finance` / `frontend-mobile` |

---

## 2. 技术栈与工程基线

| 层级 | 技术选型与强制约束 |
| :--- | :--- |
| **后端服务** | Java 21 (LTS) + Spring Boot 3.5 + Maven 多模块单体（Modular Monolith）+ MyBatis-Plus 3.5 + Flyway + MapStruct |
| **安全、缓存与调度** | Sa-Token（多通道 `StpLogic` 物理隔离）+ Redisson 单连接池（分布式锁 / 限流 / 规则缓存）+ ShedLock JDBC（`shedlock` 表 + `usingDbTime()`） |
| **数据与存储** | MySQL 8.0（共享库共享表 `tenant_id` 逻辑隔离）+ Redis 7 + S3 兼容对象存储（本地 MinIO / 生产阿里云 OSS 私有桶 STS 直传） |
| **PC 管理端 (`frontend-admin`)** | Vue 3 + TypeScript + Vite + Pinia + Element Plus + pnpm（双 axios 实例隔离平台端与租户端） |
| **移动端 / 小程序 (`frontend-mobile`)** | `uni-app CLI`（Vue 3 + TypeScript + Vite + Pinia）+ `Wot Design Uni`（一套代码编译微信小程序 + H5 兜底页） |
| **解耦与质量门禁** | MySQL 本地 Outbox（`cmn_outbox_event` + `cmn_event_consume_log` 消费幂等）；静态架构守卫测试（禁止循环依赖与跨模块查表）；`make verify` 一键验证 + `make generate-db-schema` 自动生成 Schema 快照；真实 Docker MySQL 8.0 + Redis 7 集成测试（禁 H2） |
| **数据与查询底线** | 雪花 `BIGINT` 主键、无物理外键、所有业务表含 `tenant_id` / `created_at` / `updated_at` / `extra_json` 与全量中文注释；金额统一 `BIGINT *_cents`（`Money` 值对象）；时间统一 `DATETIME(3)`（`Asia/Shanghai`）；列表统一 `timeField/from/to/sortBy/sortDir` 白名单分页 + 受控流式 UTF-8 BOM CSV 导出（时间窗/行数预检/限流/防公式注入/PII 脱敏/双留痕审计） |

---

## 3. 多租户、五通道接口与组织权限模型

### 3.1 多租户隔离模型
- **1 个 `tenant_id` = 1 家品牌方 / 总部企业**。
- 租户内部可按需启用多级组织：总部部门 / 分支机构（大区、分公司、门店）→ 外部伙伴网络（多级经销商/代理商 `partner_id` + 推广方/KOL `partner_id`）→ 终端客户。
- 所有业务实体在同一个 `tenant_id` 下统一编排，支持全局查重、公海流转、全国项目报备、跨级分润与集中结算。

### 3.2 五通道 API 物理隔离

| 通道前缀 | 使用方 | 认证隔离 | 核心职责 |
| :--- | :--- | :--- | :--- |
| `/api/platform/**` | SaaS 平台超管 | Sa-Token `StpLogic("platform")` | 租户开通/套餐/停启用、限时技术支持只读代登（默认零租户业务可见） |
| `/api/tenant/**` | 总部/大区/分公司员工 | Sa-Token `StpLogic("tenant")` | 渠道治理、线索公海、商品与控价、审批仲裁、财务核销、分润结算 |
| `/api/partner/**` | 经销商员工 / 推广方（KOL） | Sa-Token `StpLogic("partner")` | 公海抢单、私海跟进、项目报备、专属溯源码、订单、佣金与提现 |
| `/api/mall/**` | 终端客户（小程序 + H5） | Sa-Token `StpLogic("customer")` | 商品/方案与案例浏览、留资咨询、在线下单/付定金、订单与售后进度 |
| `/api/open/v1/**` | 外部商城 / 电商 / 支付 / 物联回调 | HMAC 签名 + 防重放 + 幂等键 | 支付与退款回调、外部电商订单同步、外部系统事件接入 |

### 3.3 两层数据权限（声明式元数据 + 协作人）
所有业务表必须在数据权限注册表登记（未登记 fail-closed）：
1. **组织 / 伙伴范围隔离**：
   - 总部/分支员工：`ALL_TENANT`（全租户）/ `ORG_SUBTREE`（本部门及下级辖区）/ `SELF`（仅本人）。
   - 渠道伙伴管理员：本 `partner_id`（可配是否可见下级分销子树）。
   - 渠道业务员：仅本人负责的线索/客户/项目/订单。
   - 推广方（KOL）：仅本人专属码带来的脱敏线索统计与线索费台账。
2. **记录级协作权限（`crm_member`）**：支持总部售前、技术支持、大区经理或跨区协作人以 `EDITOR`/`VIEWER` 加入具体商机或订单。

---

## 4. 系统总体架构与通用模块清单

### 4.1 总体架构图

```mermaid
flowchart TB
    subgraph TOUCH["多端触点"]
        MP["统一微信小程序（uni-app + Wot Design Uni）<br/>终端客户 / 渠道伙伴 / 推广方 / 内部管理"]
        WEB["PC 管理后台（Vue 3 + Element Plus）<br/>平台运营端 + 租户总部运营后台"]
        H5["H5 兜底页（uni-app 复用）<br/>微信外留资 / 分享落地 / 支付签署"]
    end

    subgraph CORE["核心业务域（Phase 1 MVP 落地）"]
        PLT["cc-platform<br/>SaaS租户开通/配置/代登"]
        IAM["cc-iam<br/>组织树/伙伴账号/五通道RBAC"]
        APR["cc-approval<br/>声明式多级审批引擎"]
        MST["cc-master<br/>Brand-SPU-SKU/组合方案/控价/客户/文件"]
        PRM["cc-prm<br/>多级渠道树/生命周期/一商一码/推广方"]
        CRM["cc-crm<br/>公海池/查重仲裁/快慢双轨/排他与赛马"]
        ORD["cc-order<br/>双轨订单/定金快照/逆向退单"]
        FIN["cc-finance<br/>对公核销/原路退定/收付款流水"]
        COM["cc-commission<br/>多级+极差+双主体分润引擎"]
        SET["cc-settlement<br/>四桶账本/欠款抵扣/提现对账"]
        INT["cc-integration<br/>支付退款/小程序码/开放回调ACL"]
    end

    subgraph EXT["Phase 2+ 通用 ERP 深化与 AI 插件"]
        INV["cc-inventory<br/>多仓进销存 / 批次与序列号一物一码 / 组装拆单工单"]
        SRV["cc-aftersales<br/>通用售后工单 / 服务网点 / 设备状态轻插件"]
        ANA["cc-analytics<br/>CQRS只读经营与财务分析"]
        AI["cc-assistant & cc-agent<br/>cxl-ai-copilot-kit 帮助助手 + MCP"]
    end

    subgraph BASE["共享内核与基础设施"]
        INFRA["cc-common & cc-infra<br/>Money/TenantContext/数据权限/Redisson/ShedLock/Outbox/受控CSV导出/审计"]
    end

    TOUCH --> CORE
    CORE --> BASE
    EXT -.-> BASE
```

### 4.2 后端 Maven 模块职责与分期边界

| 层级 | 模块名 | Phase 1（MVP）落地内容 | Phase 2+ 扩展内容 |
| :--- | :--- | :--- | :--- |
| **底座** | `cc-common` | `Money`（分）、`TenantContext`、统一响应/错误码、脱敏工具、`BaseEntity`、Outbox 事件与消费幂等表（`cmn_outbox_event`、`cmn_event_consume_log`） | — |
| **底座** | `cc-infra` | MyBatis-Plus 租户与声明式数据权限拦截器、Redisson 锁/限流、ShedLock、受控流式 CSV 导出、`SENSITIVE_READ` 与操作审计切面、OSS/MinIO 客户端 | `@PeriodGuard` 会计期间守卫 |
| **平台** | `cc-platform` | 最小租户开通（初始化内置角色与总部管理员）、租户启停与策略配置 | 套餐配额、限时技术支持只读代登（`IMPERSONATED`） |
| **权限** | `cc-iam` | 总部组织树（支持大区/分公司/门店）、五通道 Sa-Token 鉴权、RBAC 与数据权限范围 | 企微/钉钉扫码登录与组织同步 |
| **审批** | `cc-approval` | 声明式多级审批引擎（承接：归属仲裁、项目报备/跨区、特价破控价、退定退单、渠道准入/清退、提现审批），通过 Outbox 回调 | 复杂会签/加签与条件分支 |
| **主数据** | `cc-master` | 客户与联系人唯一主档、`Brand → SPU → SKU` 商品目录、**组合方案/选配包**（含指导价、控价红线、交易模式、默认定金、图文案例）、`FileObjectFacade` 私有 OSS 登记 | 多层级工程 BOM、仓库/库位主档、供应商主档 |
| **渠道** | `cc-prm` | 伙伴全生命周期（开发/准入/签约/评级/淘汰）、**物化路径多级关系树**（防环移线、清退下级上移 + `TerminationGuard` SPI）、自定义渠道标签、**一商一码**、推广方（KOL/KOC）档案、活动/发布会签到与承接评价 | 结算驱动自动晋升、年度任务返利阶梯考核、保证金管理 |
| **营销CRM** | `cc-crm` | 二级渠道/活动归因、联合查重防撞单、**公海池**（地域/规则派单、限量领取、超时自动回收、冷却期、转化评分）、保护期、**冲突触达日志与归属仲裁**、统一跟进时间轴、**快慢双轨**（标品快单 vs 项目商机，**项目粒度可配 `EXCLUSIVE`/`RACING`**）、意向明细支持非标（`sku_id` 可空）、协作人 `crm_member` | 老客复购/交付/质保关怀任务（`crm_care_task`）、工商信息补全、企微侧边栏 |
| **订单** | `cc-order` | 报价记录、**双轨订单模型**（MVP 优先打通大额商品微信定金锁单，模型原生兼容标品全款直购）、订单行、**锁单不可变归属/价格/政策快照**、交付验收节点、逆向退单与三态挂起 | 标品购物车全款直购、按商品类型拆单履约、电商平台订单同步 |
| **财务** | `cc-finance` | **财务手工登记线下对公收款凭证与出纳复核核销**、触发微信定金原路退还、收退款不可变流水台账 | 应收/应付台账、客户账期/授信管理、销项发票登记/红冲、日终对账与月结关账 |
| **分润** | `cc-commission` | **双主体分润引擎**（推广方线索费 + 渠道多级/极差成交佣金）、Redis 规则整包缓存、订单行粒度算分润、逆向退款精准/占比冲正 | SKU/类目精细覆盖、促销价与佣金基数分离 |
| **结算** | `cc-settlement` | **四桶结算账户**（冻结/可提现/提现中冻结/待抵扣欠款）、Append-Only 幂等账本、验收+`T+N` 自动解冻、欠款优先抵扣、提现审批与人工核销打款、月度对账单导出 | 两阶段自动打款通道与超时查单收敛 |
| **集成** | `cc-integration` | 微信支付（下单/回调验签幂等/原路退款）、小程序码生成、`/api/open/v1/**` 开放回调基础管道 | 三方打款通道、电子签章、OCR、主流电商平台同步 |
| **装配** | `cc-app` | Spring Boot 启动装配、Flyway `V1__init_schema.sql`、Outbox 派发器与事件桥接消费者、ShedLock 定时任务、生产安全校验 | — |
| **深化（二期）** | `cc-inventory` / `cc-aftersales` / `cc-analytics` / `cc-assistant` / `cc-agent` | MVP 不建模块，主表预留 `extra_json` 与只读 Facade 边界 | 通用多仓进销存（普通数量/批次效期/序列号一物一码）、组装/改装工单与质检、多责任方售后与服务网点、可选物联状态插件、CQRS 经营分析、L0 帮助助手 + L1 MCP 外部 Agent 网关 |

---

## 5. 核心通用业务闭环与规则

### 5.1 闭环一：全域获客、一商一码、公海池与双轨归属

```mermaid
flowchart LR
    SRC["来源入口<br/>总部投放 / 推广方码 / 渠道专属码 / 自主录入"] --> DUP["Redisson 分布式锁 + 联合查重<br/>(tenant_id + 手机号 / 客户名称)"]
    DUP -->|"未命中 + 渠道码/自录"| PRI["进入该渠道私海<br/>锁定保护期（租户可配，如90天）"]
    DUP -->|"未命中 + 总部投放/推广方码"| POOL["进入公海线索池<br/>（固化首次来源与推广方归因）"]
    DUP -->|"命中且已在 B 保护期内"| CONFLICT["保留原归属 B<br/>写入 crm_touch_log 触达日志"]
    CONFLICT -.->|"A 发起争议"| APR["cc-approval 归属仲裁审批<br/>区域/总部在线裁决"]
    POOL -->|"规则派单 / 渠道限量抢单"| PRI
    PRI -->|"超N天未跟进 / 超M天未转化"| POOL
    PRI -->|"快轨：标品/短周期客户"| ORD["报价 / 订单"]
    PRI -->|"慢轨：大客户/定制/项目制"| PRJ["项目商机报备<br/>项目粒度可配 EXCLUSIVE / RACING"]
    PRJ --> ORD
```

**核心通用规则**：
1. **一商一码与首次归因**：每个渠道伙伴与推广方拥有唯一带参二维码，覆盖线下活动签到、宣传物料、社交转发；客户首次扫码静默记参，建档时固化首次归因，后续扫码不覆盖。
2. **两级查重与归属冲突（保原归属 + 记触达 + 走仲裁）**：手机号盲索引或统一社会信用代码命中为**强拦截**（保留原归属 B，记录 A 的触达日志 `crm_touch_log`，可发起仲裁审批）；归一化名称（`normalized_name`）命中为**疑似撞单强预警**，防止多联系人漏查重。
3. **公海池、潜客/老客分离与防刷线索费**：
   - 租户可配最大保有上限、未跟进/未成交自动回收天数、掉公海冷却期及预警去重（`recycle_warned_at`）；`crm_lead` 带 `version` 乐观锁防并发抢单。
   - 客户区分 `PROSPECT`（未成交潜客，受公海回收约束）与 `DEAL_CUSTOMER`（已成交老客，永不掉公海）；推广方线索费只认经审核的 `is_valid_lead = 1` 有效线索。
4. **共享大客隔离与项目粒度排他/赛马**：
   - 客户区分 `EXCLUSIVE_PARTNER`（专属客户）与 `SHARED_KEY_ACCOUNT`（共享大客户）；共享大客户与赛马项目下，`crm_follow_up` 强制按 `partner_id` 隔离，各渠道仅看自家跟进与报价。
   - 标品支持跳过商机快单；项目制走 `crm_project`，按项目粒度配 `EXCLUSIVE`（排他）或 `RACING`（赛马，先锁单赢单）；商机明细 `sku_id` 可空兼容非标品。

### 5.2 闭环二：双轨订单 → 对公核销/原路退定 → 双主体分润与四桶结算

系统通过商品/订单的 `trade_mode` 支持两种交易轨道（MVP 重点跑通轨道 B，数据结构原生兼容轨道 A）：
- **轨道 A（`DIRECT_PAY` 标品全款直购）**：客户或渠道在线全款支付 → 发货履约 → 确认收货 → `T+N` 佣金解冻。
- **轨道 B（`DEPOSIT_CORP_TRANSFER` 定金锁单 + 对公核销）**：适用于高客单/需企业对公专票场景：

```mermaid
stateDiagram-v2
    [*] --> PENDING_DEPOSIT: 提交定金锁单
    PENDING_DEPOSIT --> LOCKED: 微信支付定金成功<br/>(落不可变订单快照 + 触发预计分润)
    PENDING_DEPOSIT --> CANCELLED: 超时未付 / 主动取消
    LOCKED --> CORP_PAID: 财务手工登记对公收款凭证并复核核销
    CORP_PAID --> DEPOSIT_REFUNDED: 财务触发微信定金原路退还（或抵扣）
    DEPOSIT_REFUNDED --> DELIVERED: 确认交付验收<br/>(佣金入四桶账户冻结余额)
    DELIVERED --> COMPLETED: 验收 + T+N 天无退单<br/>(冻结转可提现，有欠款优先抵扣)
    LOCKED --> REFUNDING: 锁单后退单审批中<br/>(结算挂起)
    REFUNDING --> CANCELLED: 退定成功<br/>(分润冲正 + 必要时转待抵扣欠款)
```

**核心通用规则**：
1. **建单展开组合商品 + 破控价锁价审批 + 锁单不可变快照**：
   - 任一订单行低于控价红线 `floor_price_cents` 须先走 `PRICE_OVERRIDE` 审批，通过后锁价且仅在 `quote_expire_at` 有效期内可支付。
   - 组合商品在**建单（`PENDING_PAY`）瞬间**完成父子行展开、最大余数法（`MoneyAllocator`）精确分摊并固化 `bundle_bom_snapshot_json`；支付锁单瞬间固化归属链、价格与分润规则快照。
2. **多笔对公核销、双定金处置与月结锁账**：
   - 同一订单支持多笔对公转账累加 `paid_amount_cents`，支持 `REFUND_ON_CORP_PAID`（对公全款后原路退定）与 `DEDUCT_AS_PAYMENT`（定金直接抵扣货款）双模式；原路退款强幂等防重。
   - `fin_payment_record` 严格区分 `biz_occurred_at`（实际到账日）与 `created_at`（录入日），并受 `plt_tenant_setting.accounting_lock_date` 月结锁账保护（过锁账期仅允许当期红冲）；所有状态机表带 `version` 乐观锁。
3. **双主体分润 + 四桶账本**：
   - 同时支持**推广方线索费**（有效线索审核/锁单/验收触发）与**渠道多级/极差成交佣金**（只对叶子订单行计佣，不重复计算父行）。
   - 账户四桶（冻结、可提现、提现中冻结、待抵扣欠款）+ Append-Only 流水账本；已提现订单逆向退款自动转入待抵扣欠款，后续新佣金解冻时优先抵扣。

---

## 6. 跨模块依赖与 Outbox 事件契约

严禁循环依赖与跨模块直连对方数据库表（由静态架构守卫强制拦截）：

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

---

## 7. 核心领域表结构草案（MVP 压平基线）

> 所有业务表统一包含：`id BIGINT`（雪花）、`tenant_id BIGINT`、`created_at DATETIME(3)`、`updated_at DATETIME(3)`、`created_by BIGINT`、`updated_by BIGINT`、`extra_json JSON` 与全量中文注释；第三方框架表仅白名单豁免 `shedlock`。

| 模块 | 核心表 | 职责摘要 |
| :--- | :--- | :--- |
| **`cc-common`** | `cmn_outbox_event`、`cmn_event_consume_log`、`cmn_audit_log`、`shedlock` | Outbox 事务事件、消费幂等去重、操作与 `SENSITIVE_READ` 审计、定时锁 |
| **`cc-platform`** | `plt_tenant`、`plt_audit_log` | 租户主档与策略配置（保护期、解冻天数、公海规则、默认交易/赛马模式）、平台审计 |
| **`cc-iam`** | `iam_org`、`iam_user`、`iam_role`、`iam_user_role` | 租户组织树（总部/大区/分公司/门店）、统一用户（`HQ`/`PARTNER`/`PROMOTER`/`CUSTOMER`）、角色与数据权限 |
| **`cc-approval`** | `apr_rule`、`apr_instance`、`apr_task` | 声明式审批规则、审批实例、待办任务 |
| **`cc-master`** | `mst_brand`、`mst_category`、`mst_spu`、`mst_sku`、`mst_sku_barcode`、`mst_sku_bundle_item`、`mst_customer`、`mst_contact`、`mst_file_object` | 品牌/分类树/SPU/SKU（单品、固定组合装、可选配方案、耗材统一一等公民）、一物多码箱规换算、1 层 BOM 与选配规则、唯一客户主档、私有 OSS 文件登记 |
| **`cc-prm`** | `prm_partner`、`prm_partner_level`、`prm_partner_move_log`、`prm_qr_code`、`prm_event` | 渠道商与推广方主档（含物化路径 `tree_path` 与自定义背景标签）、等级、移线史、一商一码、线下活动/发布会 |
| **`cc-crm`** | `crm_channel`、`crm_campaign`、`crm_lead`、`crm_touch_log`、`crm_project`、`crm_project_item`、`crm_project_participant`、`crm_follow_up`、`crm_member`、`crm_pool_rule` | 获客渠道与活动、线索与公海状态、冲突触达日志、项目商机（`compete_mode`）、非标兼容意向明细（`sku_id` 可空）、赛马参与者隔离、统一跟进、协作人权限、公海规则 |
| **`cc-order`** | `ord_order`、`ord_order_item`、`ord_order_snapshot`、`ord_reverse_order` | 双轨主订单（`trade_mode`）、订单行、不可变归属/价格/规则快照、逆向退单 |
| **`cc-finance`** | `fin_payment_record` | 在线支付/定金、财务手工登记对公收款凭证与复核、原路退款不可变流水 |
| **`cc-commission`** | `com_rule`、`com_rule_override`、`com_record`、`com_reversal` | 双主体分润规则（多级/极差/推广方线索费）、SKU/类目覆盖、订单行分润明细、逆向冲正单 |
| **`cc-settlement`** | `set_account`、`set_ledger`、`set_withdrawal`、`set_statement` | 四桶结算账户、Append-Only 幂等流水账本、提现申请、月度对账单 |
| **`cc-integration`** | `int_callback_log` | 支付/退款及开放回调验签与幂等日志 |

---

## 8. 统一双端前端规划

### 8.1 PC 管理后台（`frontend-admin`：Vue 3 + TS + Element Plus）
- 复用双仓统一的**单据服务端分页 + 受控流式 CSV 导出**体系。
- 同工程双 axios 实例隔离：`/platform/**`（SaaS 平台运营）与 `/tenant/**`（总部/分支运营：渠道网络与评级、一商一码、公海与仲裁、商品/方案与控价、双轨订单与财务对公核销、分润规则与四桶结算）。

### 8.2 统一微信小程序 & H5 兜底（`frontend-mobile`：uni-app CLI + Wot Design Uni）
同一套代码编译微信小程序与 H5 兜底页，按登录身份动态渲染视图：
- **终端客户视角（默认）**：品牌与案例展示、商品/方案导购、一键留资、在线下单/付定金、订单与退定进度。
- **渠道伙伴视角**：工作台（待跟进/即将掉公海/公海抢单）、线索与客户、项目报备与仲裁、带码转发商品页（一键切客户预览）、专属二维码、四桶佣金与提现。
- **推广方（KOL）轻视角**：专属溯源码、带来线索脱敏统计与线索费台账。
- **内部管理视角**：核心简报、仲裁/报备/特价审批待办、活动扫码核销签到。

---

## 9. 典型行业租户配置示例（验证通用性，零代码定制）

同一套系统，不同租户只需开关配置即可适配完全不同的行业：

| 租户类型 | 商品与库存模式 | 线索与归属策略 | 交易与结算轨道 | 分润策略 |
| :--- | :--- | :--- | :--- | :--- |
| **商贸 / 快消批发** | 标准 SKU + 数量/批次库存 | 区域归属 + 商贸快轨（跳过商机直接下单） | 标品全款直购 + 账期月结（二期） | 多级分佣 + 等级极差 + 阶梯返利 |
| **离散制造 / 工业设备** | SPU/SKU + 非标意向明细 + 序列号一物一码（二期） | 总部投流公海 + 大客户项目报备（排他/赛马按项目配） | 线上定金锁单 + 线下对公打款核销 | 渠道项目佣金 + 区域管理津贴 |
| **特种装备与生态配件（如蜂鸟科技）** | 高客单组合方案（整机+设备）+ 低客单生态标品 | 一商一码 + 公海限量抢单赛马 + 全国行业大客项目赛马 | 整机走定金锁单+对公核销+原路退定；生态标品走直购+全渠道控价 | 推广方（KOL）线索费 + 经销商成交佣金 |

---

## 10. 分期实施路线

- **Phase 1（MVP 基础体验版，目标 1 个月出体验账号）**：
  - 跑通 14 个核心模块（含 `cc-app`）的 MVP 切片：`一商一码/获客 → 公海/报备/仲裁 → 定金锁单 → 财务对公核销与原路退定 → 双主体分润与四桶结算`，配套 `make verify` 门禁与单机 Docker 演示环境。
- **Phase 2（通用进销存 ERP 深化 + AI 接入）**：
  - 扩展 `cc-inventory`（多仓进销存、数量/批次/序列号一物一码、拆单与组装加工工单）、`cc-aftersales`（多责任方售后网点 + 可选物联状态轻插件）、`cc-analytics`（CQRS 经营/财务分析）、`cxl-ai-copilot-kit`（`cc-assistant` L0 帮助助手 + `cc-agent` L1 MCP 网关）及标品全款直购/电商同步。
- **Phase 3（生态提效）**：
  - 企微/钉钉打通、电子签章、银企直连与自动开票、客户授信账期管理、管理层实时数据大屏。

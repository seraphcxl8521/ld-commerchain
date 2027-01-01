# ld-commerchain 数据库表结构设计基线（MVP 53 表）

> **对应物理 DDL 草案**：[V1__init_schema_draft.sql](../sql/V1__init_schema_draft.sql)  
> **对齐规范**：融合 `ld-distro-dms`、`ld-car-dealership-erp` 与 `cxl-ecom-erp` 三大工程基线（MySQL 8.0 / InnoDB / `utf8mb4_0900_ai_ci`）。

---

## 1. 建表 8 条硬约束（入库与门禁必检）

1. **0 物理外键 & 0 自增主键**：全部业务主键采用雪花算法 `BIGINT`，跨表仅逻辑关联（禁止跨模块 SQL JOIN）。
2. **共享库共享表多租户隔离**：所有租户业务表必含 `tenant_id BIGINT NOT NULL`，且作为联合索引最左前缀；平台级元表（`plt_tenant`、`plt_audit_log`）与框架表（`shedlock`）显式登记白名单。
3. **统一金额与时间类型**：金额统一 `BIGINT`（单位：分，后缀 `_cents`）；时间统一 `DATETIME(3)`（`Asia/Shanghai`）；每张业务表必含 `created_at`、`updated_at`、`extra_json`（`shedlock` 按第三方框架表豁免）。
4. **全量中文注释**：所有表与字段必须携带中文 `COMMENT`。
5. **软删除与唯一索引兼容**：支持软删除的表统一采用 `deleted_at DATETIME(3) NULL` + `delete_token BIGINT NOT NULL DEFAULT 0`（未删为 0，软删置为该行 `id`），所有唯一索引必须携带 `delete_token`。
6. **敏感手机号三列存储**：统一采用 `mobile_encrypted`（AES-GCM 密文）+ `mobile_hash`（带盐 HMAC-SHA256 盲索引，用于精确查重防撞单）+ `mobile_masked`（列表脱敏展示），读取明文走独立授权接口并记录 `cmn_audit_log(action='SENSITIVE_READ')`。
7. **Append-Only 不可变表**：`cmn_outbox_event`、`cmn_event_consume_log`、`cmn_audit_log`、`plt_audit_log`、`prm_partner_move_log`、`crm_touch_log`、`ord_order_snapshot`、`fin_payment_record`、`com_reversal`、`set_ledger`、`int_callback_log` 严禁物理删除与篡改历史金额。
8. **数据权限注册（Fail-Closed）**：每张业务表必须在数据权限注册表中归类（平台级 / 租户共享 / 组织辖区 / 伙伴隔离 / 赛马参与者隔离 / 个人仅本人），未登记表默认拒绝访问。
9. **状态机乐观锁与财务锁账底线**：核心状态机主表（`apr_instance`、`crm_lead`、`crm_project`、`ord_order`、`ord_reverse_order`、`set_account`、`set_withdrawal`）强制携带 `version INT` 乐观锁防并发错乱；财务流水与账本写入强制校验业务实际发生时间 `biz_occurred_at > plt_tenant_setting.accounting_lock_date`，过锁账期仅允许当期红冲。

---

## 2. 分模块表清单与数据权限归属（共 53 张表）

| 模块 | 表数 | 表名 | 数据权限级别 | 关键设计要点 |
| :--- | :---: | :--- | :--- | :--- |
| **`cc-common`** | 4 | `cmn_outbox_event`<br/>`cmn_event_consume_log`<br/>`cmn_audit_log`<br/>`shedlock` | 基础设施 / 租户隔离 | 本地事务 Outbox + `(tenant_id, consumer_group, event_key)` 幂等去重 + 操作与敏感读取审计 + ShedLock 框架锁 |
| **`cc-platform`** | 3 | `plt_tenant`<br/>`plt_tenant_setting`<br/>`plt_audit_log` | 平台级 / 租户配置 | 1 个 `tenant_id` = 1 家总部公司；保护期、赛马默认模式、交易默认模式、解冻天数全在 `plt_tenant_setting` 租户级可配 |
| **`cc-iam`** | 4 | `iam_org`<br/>`iam_user`<br/>`iam_role`<br/>`iam_user_role` | 租户级 / 组织树 | 内部组织树采用物化路径 `tree_path`；`iam_user` 统一承接五通道登录与小程序“一端多视角”，带 `token_version` 秒级踢下线 |
| **`cc-approval`** | 3 | `apr_rule`<br/>`apr_instance`<br/>`apr_task` | 租户级 / 待办人隔离 | 统一承接 7 类高风险动作审批（仲裁、报备、破控价、退单、准入、清退、提现），结果经 Outbox 回调 |
| **`cc-master`** | 9 | `mst_brand`<br/>`mst_category`<br/>`mst_spu`<br/>`mst_sku`<br/>`mst_sku_barcode`<br/>`mst_sku_bundle_item`<br/>`mst_customer`<br/>`mst_contact`<br/>`mst_file_object` | 租户共享 / 客户归属过滤 | 融合 `cxl-ecom-erp` 商品模型：多级分类树 `mst_category`、一物多码箱规 `mst_sku_barcode`、组合商品作为 `mst_sku` 一等公民 + 1 层 BOM `mst_sku_bundle_item`；`mst_customer` 支持 `normalized_name` 查重、`ownership_mode`（专属/共享大客）与 `lifecycle_status`（仅潜客受公海回收约束，老客永不掉公海） |
| **`cc-prm`** | 5 | `prm_partner_level`<br/>`prm_partner`<br/>`prm_partner_move_log`<br/>`prm_qr_code`<br/>`prm_event` | 租户级 / 伙伴树隔离 | `prm_partner` 统一管理经销商（`DEALER`）与推广方（`PROMOTER`），物化路径树支持防环移线与清退上移；`prm_qr_code` 支撑一商一码全域溯源 |
| **`cc-crm`** | 11 | `crm_channel`<br/>`crm_campaign`<br/>`crm_lead`<br/>`crm_touch_log`<br/>`crm_dispute_ticket`<br/>`crm_project`<br/>`crm_project_item`<br/>`crm_project_participant`<br/>`crm_follow_up`<br/>`crm_member`<br/>`crm_pool_rule` | 伙伴隔离 + 协作人 + 赛马参与者隔离 | 公海池限量领取与自动回收；冲突保原归属 + `crm_touch_log` 留痕 + `crm_dispute_ticket` 仲裁；`crm_project.compete_mode` 项目粒度可配排他/赛马；`crm_project_item.sku_id` 可空兼容非标品；`crm_project_participant` 实现赛马报价隔离 |
| **`cc-order`** | 4 | `ord_order`<br/>`ord_order_item`<br/>`ord_order_snapshot`<br/>`ord_reverse_order` | 伙伴隔离 / 客户本人 | `trade_mode` 原生兼容标品直购与定金锁单对公核销；内置破控价审批锁价与有效期、`paid_amount_cents` 支持分批对公打款与定金抵扣/原路退定双模式；**建单瞬间完成组合商品父子行展开 + BOM 快照固化 + `MoneyAllocator` 最大余数法分摊**；全状态机带 `version` 乐观锁 |
| **`cc-finance`** | 1 | `fin_payment_record` | 租户财务 / 订单关联 | Append-Only 资金流水，支持同订单多笔对公回单累加核销与原路退定；区分 `biz_occurred_at`（银行实际到账时间）与 `created_at`，受 `accounting_lock_date` 月结锁账保护 |
| **`cc-commission`** | 4 | `com_rule`<br/>`com_rule_override`<br/>`com_record`<br/>`com_reversal` | 租户级 / 受益伙伴本人 | 双主体（渠道成交佣金 + 推广方线索费）、多级与极差策略、按类目/SKU/方案覆盖、逆向冲正单 |
| **`cc-settlement`** | 4 | `set_account`<br/>`set_ledger`<br/>`set_withdrawal`<br/>`set_statement` | 租户财务 / 伙伴本人 | 四非负余额桶（冻结/可提现/提现中/待抵扣欠款）+ 乐观锁 + Append-Only 幂等账本 + 提现审批与月度对账单 |
| **`cc-integration`** | 1 | `int_callback_log` | 平台 / 租户只读 | 微信支付/退款及开放回调验签与幂等去重日志 |

---

## 3. 核心表关系图（ER 逻辑视图）

```mermaid
erDiagram
    plt_tenant ||--|| plt_tenant_setting : "1:1 策略配置"
    plt_tenant ||--o{ iam_org : "内部组织树"
    plt_tenant ||--o{ prm_partner : "多级伙伴与推广方"
    prm_partner ||--o{ prm_qr_code : "一商一码"
    prm_partner ||--o{ iam_user : "伙伴业务员账号"
    prm_partner ||--|| set_account : "四桶结算账户"

    mst_spu ||--o{ mst_sku : "单品/组合SKU"
    mst_sku ||--o{ mst_sku_barcode : "一物多码与箱规"
    mst_sku ||--o{ mst_sku_bundle_item : "1层BOM与选配组"
    mst_customer ||--o{ mst_contact : "联系人"
    crm_lead ||--o{ crm_touch_log : "冲突触达证据"
    crm_lead ||--o{ crm_dispute_ticket : "归属仲裁"
    mst_customer ||--o{ crm_project : "慢轨项目商机"
    crm_project ||--o{ crm_project_item : "意向明细(sku可空)"
    crm_project ||--o{ crm_project_participant : "赛马参与者隔离"

    ord_order ||--o{ ord_order_item : "订单行(计佣粒度)"
    ord_order ||--|| ord_order_snapshot : "锁单不可变快照"
    ord_order ||--o{ ord_reverse_order : "逆向退单"
    ord_order ||--o{ fin_payment_record : "定金/对公核销/原路退定"

    ord_order_item ||--o{ com_record : "分润/线索费明细"
    com_record ||--o{ com_reversal : "逆向冲正"
    set_account ||--o{ set_ledger : "Append-Only账本"
    set_account ||--o{ set_withdrawal : "提现单"
```

---

## 4. Phase 2 预留扩展说明（不改 V1 基线）

- `cc-inventory`（二期新增表）：`inv_warehouse`、`inv_stock`、`inv_stock_batch`、`inv_asset_serial`（序列号一物一码，逻辑关联 `mst_sku.id` 与 `ord_order_item.id`）、`inv_work_order`（组装/加工/拆单履约工单）。
- `cc-aftersales`（二期新增表）：`aft_service_network`（服务网点）、`aft_work_order`（售后工单）、`aft_device_telemetry`（可选设备物联状态轻展示）。
- `cc-analytics` / `cc-assistant` / `cc-agent`（二期直接复用 `cxl-ai-copilot-kit` 与既定 `ana_*` / `ai_assistant_*` / `agt_oauth_*` 表结构）。

# GLOSSARY.md

`ld-commerchain` 领域核心术语表。本文统一业务沟通、产品规格、代码命名与数据库建模的权威语义；文档与代码中应严格使用标准术语，避免使用 `_Avoid_` 中列出的模糊近义词。

---

## 1. 平台、租户与身份通道

**租户（Tenant）**：
平台上独立运营自身商品目录、渠道网络、客户资产、订单与账务体系的品牌方或总部企业（`1 tenant_id = 1 家总部公司`）。
_Avoid_：商户、工作空间、集团账号

**平台超级管理员（Platform Admin）**：
负责 SaaS 平台级运维与治理的运营身份，负责租户开通、套餐配额与启停管理，默认不具备查看任何租户内部业务单据的权限。
_Avoid_：系统用户、总管理员

**总部员工（HQ User）**：
归属于特定 **租户（Tenant）** 内部组织树（总部、大区、分公司、部门、门店）的工作人员，通过 `/api/tenant/**` 通道访问运营后台或小程序内部管理视角。
_Avoid_：后台用户、普通管理员

**渠道伙伴（Channel Partner / Dealer）**：
在特定 **租户（Tenant）** 下签约、负责客户跟进、项目报备、成交与服务的外部经销/代理组织（`partner_type = 'DEALER'`），支持多级树形结构。
_Avoid_：推客、下线、外包商

**推广方（Promoter / KOL / KOC）**：
在特定 **租户（Tenant）** 下仅负责内容引流与线索触达、不要求具备商务成交与交付能力的外部合作个人或机构（`partner_type = 'PROMOTER'`），主要按 **线索费（Lead Fee）** 或一次性投放结算。
_Avoid_：网红、中介、分销商

**一端多视角（Unified Multi-Role Mini-Program）**：
终端客户、渠道伙伴、推广方与总部员工共用同一个微信小程序入口，系统按登录后绑定的账号身份动态渲染对应功能视图与底部导航，避免多小程序割裂。
_Avoid_：多端小程序、切换 App

---

## 2. 商品、组合装与金额分摊

**组合商品（Bundle SKU）**：
作为 `mst_sku` 一等公民存在的套餐或选配方案，分为 **固定组合装（Fixed Bundle）**（`sku_type = 'BUNDLE'`，固定子项配比）与 **可选配组合方案（Configurable Bundle）**（`sku_type = 'CONFIGURABLE_BUNDLE'`，支持必选/可选分组与选配加价）。
_Avoid_：打包品、组合链接、虚拟商品

**1 层 BOM（Single-Level BOM）**：
**组合商品（Bundle SKU）** 构成明细的强约束规范：父组合 SKU 的子项仅允许引用单品 SKU（`sku_type = 'SINGLE'`），禁止组合套组合，避免递归计算与库存死锁。
_Avoid_：多层物料清单、嵌套套装

**控价红线（Floor Price）**：
租户为每个 SKU 或组合商品设定的全渠道最低允许成交单价（`floor_price_cents`）；任一订单行报价低于此红线时，必须触发破控价特价审批并锁价。
_Avoid_：成本价、底价、进货价

**一物多码与箱规换算（Multi-Barcode & UOM Conversion）**：
允许同一单品 SKU 绑定多个商品条码或外箱码并配置换算率（如 `1 箱 = 24 件`），库存账面永远以最小计量单位存储，扫码作业自动折算。
_Avoid_：多规格、辅助 SKU

**最大余数法（Largest Remainder Allocation）**：
将一次性总额（如组合商品实付、整单优惠）分摊到多条明细行时的确定性算法（小数降序 → 权重降序 → 行 ID 升序分配尾差），确保分摊总和严格等于原总额。
_Avoid_：四舍五入分摊、手工补差

**累计倒挤法（Cumulative Remainder Allocation）**：
同一订单行分批发货、分批部分退款或同批次分次出库时的确定性金额/成本分摊算法，第 `k` 次金额等于累计应摊额减去此前已摊额，确保末次零尾差。
_Avoid_：按比例乘法、均摊

---

## 3. 渠道网络与全域溯源

**物化路径树（Materialized Path Tree）**：
在 `iam_org` 与 `prm_partner` 中通过 `tree_path` 字段（如 `/0/1001/1005/`）表达多级上下级层级关系，支持高效子树查询、防环校验与移线。
_Avoid_：递归树、上下线表

**移线（Re-parenting）**：
租户后台人工调整某位 **渠道伙伴（Channel Partner）** 上级节点的操作；移线时下级子树跟随移动、禁止成环，且仅影响后续新订单的 **锁单不可变快照（Order Snapshot）**。
_Avoid_：转团队、改归属

**清退（Termination）**：
对 **渠道伙伴（Channel Partner）** 执行的不可逆退出操作；清退前须通过 `TerminationGuard` SPI 校验无在途打款并结清或人工核销结算账户，清退后直属下级自动上移挂靠。
_Avoid_：删除经销商、拉黑

**一商一码（Partner Traceable QR Code）**：
为每个签约 **渠道伙伴（Channel Partner）** 或 **推广方（Promoter）** 生成的全局唯一带参小程序码（`scene_code`），用于线下活动签到、宣传物料与社交转发；客户首次扫码静默记录来源，建档时固化首次归因且不被后续扫码覆盖。
_Avoid_：推广链接、普通二维码

---

## 4. CRM、公海池与双轨归属

**两级查重（Two-Tier Deduplication）**：
录入线索或客户时的防撞单校验机制：手机号盲索引（`mobile_hash`）或统一社会信用代码命中为**强拦截**；归一化名称（`normalized_name`）命中为**疑似撞单强预警**。
_Avoid_：模糊搜索、重名检查

**冲突触达日志（Conflict Touch Log）**：
当客户通过渠道 A 的专属码留资或被 A 录入，但查重命中该客户已在渠道 B 的 **保护期（Protection Window）** 内时，系统保留原归属 B 并在 `crm_touch_log` 写入 A 的触达证据，作为后续仲裁依据。
_Avoid_：撞单记录、抢单日志

**归属仲裁（Attribution Dispute）**：
渠道伙伴对保护期归属存在争议时，附带 **冲突触达日志（Conflict Touch Log）** 与沟通证据发起的在线申诉流程，经审批引擎裁决后方可变更归属并留痕审计。
_Avoid_：申诉单、投诉单

**专属客户 vs 共享大客户（Exclusive Partner vs Shared Key Account）**：
客户主档的两种权限隔离模式：`EXCLUSIVE_PARTNER` 按单一归属渠道商隔离；`SHARED_KEY_ACCOUNT` 适用于全国性行业大客户，不锁死单一渠道，各渠道仅可见基础档案、自家跟进记录及各自参与的项目与订单。
_Avoid_：公海客户、VIP 客户

**潜客 vs 老客（Prospect vs Deal Customer）**：
客户主档的生命周期状态：`PROSPECT`（未成交潜客）受保护期与超时掉公海规则约束；`DEAL_CUSTOMER`（已成交老客）永不掉入公海，仅触发复购或维保关怀。
_Avoid_：新客、普通客户

**公海池（Public Lead Pool）**：
存放总部投流、推广方带来或超时未跟进/未转化自动回收的线索池；支持按地域规则派单或由渠道商在保有上限内限量抢单，并基于转化率评价渠道承接能力。
_Avoid_：线索库、未分配列表

**排他模式 vs 赛马模式（Exclusive Mode vs Racing Mode）**：
项目商机（`crm_project`）按项目粒度可配置的两种竞争规则：`EXCLUSIVE` 仅允许 1 家主报备渠道锁定跟进；`RACING` 允许多个渠道挂载为独立参与者（报价与跟进互不可见），率先完成订单锁单的一方自动赢单并关闭其余参与者。
_Avoid_：独家代理、抢单模式

---

## 5. 双轨交易、财审与四桶结算

**双轨交易模式（Dual Trade Mode）**：
订单按商品与业务场景支持的两种交易链路：`DIRECT_PAY`（标品在线全款直购）与 `DEPOSIT_CORP_TRANSFER`（高客单商品线上支付小额定金锁单 + 线下单笔或多笔对公打款凭证核销 + 原路退定或定金抵扣）。
_Avoid_：线上订单/线下订单

**父子订单行（Parent-Child Order Line）**：
**组合商品（Bundle SKU）** 建单瞬间自动展开的明细结构：1 条父展示行（`is_bundle_parent = 1`）供客户前台查看，N 条叶子子行（`is_bundle_parent = 0`）按 **最大余数法（Largest Remainder Allocation）** 分摊实付金额，作为分润、部分退款与二期扣库的唯一核算粒度。
_Avoid_：拆单、子订单

**锁单不可变快照（Order Snapshot）**：
订单锁单瞬间固化落库的不可变快照（`ord_order_snapshot`）及建单固化的 BOM 快照（`bundle_bom_snapshot_json`），包含归属伙伴及其上级链、推广方、价格与控价、分润规则版本，确保后续调政策、移线或改配不影响历史账目。
_Avoid_：订单备份、缓存数据

**逆向三态（Reverse Order Tri-State）**：
逆向退单（`ord_reverse_order`）的三种核心状态：`PROCESSING`（处理中，挂起对应订单的佣金解冻结算）、`REFUNDED`（已退款，触发精准/占比分润冲正）、`CLOSED`（驳回关闭，解除结算挂起）。
_Avoid_：售后状态、退货单状态

**月结锁账日（Accounting Lock Date）**：
租户配置的财务关账截止日期（`plt_tenant_setting.accounting_lock_date`）；任何业务实际发生时间早于或等于该日期的财务流水与结算单据严禁修改或补录，纠错一律在当前未关账期生成红冲流水。
_Avoid_：结算日、对账日

**双主体分润（Dual-Subject Commission）**：
系统同时核算两类外部合作方的费用：面向 **推广方（Promoter）** 的 **线索费（Lead Fee）**（仅认经审核的有效线索或关联锁单）与面向 **渠道伙伴（Channel Partner）** 的多级/等级极差 **成交佣金（Sales Commission）**。
_Avoid_：统一返点、推广费

**四桶结算账户（Four-Bucket Settlement Account）**：
每个渠道伙伴或推广方在租户下的资金账户，由四个非负余额桶组成：**冻结余额（Frozen）**、**可提现余额（Available）**、**提现中冻结（Withdrawing）** 与 **待抵扣欠款（Debt / Arrears）**，配合 Append-Only 幂等账本记账；存在欠款时禁止提现，新解冻佣金优先自动抵扣。
_Avoid_：余额钱包、资金池

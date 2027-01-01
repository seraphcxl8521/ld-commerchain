-- ============================================================================
-- ld-commerchain 初始化数据库结构草案（V1 压平基线）
-- 定位：全行业通用多租户分销、营销与进销存 ERP 一体化 SaaS（Phase 1 MVP，共 53 张表：52 张业务表 + 1 张 shedlock 框架表）
-- 约束：
--   1. MySQL 8.0 / InnoDB / utf8mb4_0900_ai_ci；0 物理外键；0 自增主键（全部雪花算法 BIGINT）。
--   2. 金额统一 BIGINT（单位：分，*_cents）；时间统一 DATETIME(3)（Asia/Shanghai）。
--   3. 全部表与列携带中文 COMMENT；全部业务表含 created_at、updated_at、extra_json（shedlock 显式豁免）。
--   4. 软删表统一 deleted_at + delete_token（未删为 0，软删置为该行 id），唯一索引必含 tenant_id 与 delete_token。
--   5. 敏感手机号统一三列：*_encrypted（AES-GCM 密文）、*_hash（带盐 HMAC-SHA256 盲索引）、*_masked（脱敏展示）。
--   6. 审计、账本、快照、触达日志、Outbox 等表为 Append-Only（只追加不可删改）。
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. cc-common（基础设施，4 张）
-- ----------------------------------------------------------------------------

CREATE TABLE cmn_outbox_event (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    aggregate_type VARCHAR(64) NOT NULL COMMENT '聚合类型（ORDER/COMMISSION/SETTLEMENT/APPROVAL/CRM）',
    aggregate_id BIGINT NOT NULL COMMENT '聚合根 ID',
    event_type VARCHAR(128) NOT NULL COMMENT '事件类型（如 ORDER_LOCKED、ORDER_DELIVERED、APPROVAL_DECIDED）',
    payload_json JSON NOT NULL COMMENT '事件负载 JSON（必须包含 tenant_id 用于消费者恢复上下文）',
    status VARCHAR(16) NOT NULL DEFAULT 'NEW' COMMENT '投递状态：NEW=待投递，SENT=已投递，FAILED=死信失败',
    retry_count INT NOT NULL DEFAULT 0 COMMENT '已重试次数',
    next_retry_at DATETIME(3) NULL COMMENT '下次重试时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_status_retry (status, next_retry_at),
    KEY idx_tenant_agg (tenant_id, aggregate_type, aggregate_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='本地事务事件表（Outbox，只追加不可删除）';

CREATE TABLE cmn_event_consume_log (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    consumer_group VARCHAR(64) NOT NULL COMMENT '消费者分组标识',
    event_key VARCHAR(128) NOT NULL COMMENT '幂等事件键（如 COM_CALC:orderId）',
    consumed_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '首次消费时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_consumer_event (tenant_id, consumer_group, event_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='通用事件消费幂等去重表（只追加不可删除）';

CREATE TABLE cmn_audit_log (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NULL COMMENT '租户 ID（平台或开放接口级操作可为空）',
    channel VARCHAR(16) NOT NULL COMMENT '访问通道：platform/tenant/partner/mall/open',
    operator_id BIGINT NULL COMMENT '操作人账号 ID',
    action VARCHAR(64) NOT NULL COMMENT '操作动作编码（含 SENSITIVE_READ 明文读取审计）',
    target_type VARCHAR(64) NOT NULL COMMENT '操作对象类型',
    target_id VARCHAR(128) NULL COMMENT '操作对象 ID',
    result VARCHAR(16) NOT NULL COMMENT '操作结果：SUCCESS/FAIL',
    client_ip VARCHAR(64) NULL COMMENT '客户端 IP',
    detail VARCHAR(1024) NULL COMMENT '操作摘要（严禁写入明文 PII、密码、Token 或密钥）',
    trace_id VARCHAR(64) NULL COMMENT '链路追踪 ID',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_created (tenant_id, created_at),
    KEY idx_tenant_operator (tenant_id, operator_id, created_at),
    KEY idx_tenant_action (tenant_id, action, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='统一操作与敏感读取审计日志表（只追加不可删除）';

CREATE TABLE shedlock (
    name VARCHAR(64) NOT NULL COMMENT '定时任务锁名称',
    lock_until TIMESTAMP(3) NOT NULL COMMENT '锁定截止时间',
    locked_at TIMESTAMP(3) NOT NULL COMMENT '加锁时间',
    locked_by VARCHAR(255) NOT NULL COMMENT '加锁实例标识',
    PRIMARY KEY (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='ShedLock 分布式定时任务锁表（第三方框架表，豁免通用列约束）';

-- ----------------------------------------------------------------------------
-- 2. cc-platform（SaaS 平台运营，3 张）
-- ----------------------------------------------------------------------------

CREATE TABLE plt_tenant (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成，即 tenant_id）',
    tenant_code VARCHAR(64) NOT NULL COMMENT '租户编码（平台内唯一）',
    tenant_name VARCHAR(128) NOT NULL COMMENT '租户名称（品牌方/总部公司名称）',
    industry_code VARCHAR(32) NULL COMMENT '所属行业标签（通用配置参考，不影响内核逻辑）',
    logo_url VARCHAR(512) NULL COMMENT '租户标志图 URL',
    theme_color VARCHAR(16) NULL COMMENT '租户主题色（#RRGGBB）',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=正常，SUSPENDED=停用，EXPIRED=到期',
    contact_name VARCHAR(64) NULL COMMENT '联系人姓名',
    contact_phone_encrypted VARCHAR(512) NULL COMMENT '联系人手机号（AES-GCM 密文）',
    contact_phone_masked VARCHAR(32) NULL COMMENT '联系人手机号（脱敏展示）',
    expired_at DATETIME(3) NULL COMMENT '服务到期时间',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌（未删为 0，软删置为 id）',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_code (tenant_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='SaaS 平台租户主表（1 租户 = 1 家总部公司）';

CREATE TABLE plt_tenant_setting (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    lead_protect_days INT NOT NULL DEFAULT 90 COMMENT '默认线索/客户保护期天数',
    default_compete_mode VARCHAR(16) NOT NULL DEFAULT 'EXCLUSIVE' COMMENT '默认项目竞争模式：EXCLUSIVE=排他，RACING=多方赛马',
    default_trade_mode VARCHAR(32) NOT NULL DEFAULT 'DEPOSIT_CORP_TRANSFER' COMMENT '默认交易模式：DIRECT_PAY/DEPOSIT_CORP_TRANSFER',
    settlement_window_days INT NOT NULL DEFAULT 7 COMMENT '验收后佣金冻结解冻天数（T+N）',
    max_commission_depth TINYINT NOT NULL DEFAULT 2 COMMENT '最大多级分佣深度',
    auto_approve_partner TINYINT(1) NOT NULL DEFAULT 0 COMMENT '渠道伙伴入驻是否自动通过：0=人工审批，1=自动通过',
    withdraw_min_cents BIGINT NOT NULL DEFAULT 0 COMMENT '最低提现金额（分）',
    withdraw_fee_rate_bps INT NOT NULL DEFAULT 0 COMMENT '提现手续费率（万分比）',
    accounting_lock_date DATE NULL COMMENT '财务月结锁账截止日（早于或等于此日的财务流水与结算单据严禁修改或补录，纠错仅走当前期红冲）',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_setting (tenant_id, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='租户级通用业务策略配置表（与租户 1:1）';

CREATE TABLE plt_audit_log (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    platform_user_id BIGINT NULL COMMENT '平台操作人 ID',
    platform_user_name VARCHAR(64) NOT NULL COMMENT '平台操作人名称',
    action VARCHAR(64) NOT NULL COMMENT '平台操作动作编码',
    target_tenant_id BIGINT NULL COMMENT '目标租户 ID',
    target_type VARCHAR(64) NULL COMMENT '目标对象类型',
    target_id BIGINT NULL COMMENT '目标对象 ID',
    summary VARCHAR(512) NULL COMMENT '操作摘要',
    result VARCHAR(16) NOT NULL COMMENT '执行结果：SUCCESS/FAIL',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_plt_audit_tenant (target_tenant_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='平台运营审计日志表（只追加不可删除）';

-- ----------------------------------------------------------------------------
-- 3. cc-iam（组织树、统一账号与五通道 RBAC，4 张）
-- ----------------------------------------------------------------------------

CREATE TABLE iam_org (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    parent_id BIGINT NOT NULL DEFAULT 0 COMMENT '父组织 ID（0 表示总部根节点）',
    tree_path VARCHAR(512) NOT NULL COMMENT '物化路径（如 /0/1001/1002/）',
    org_code VARCHAR(64) NOT NULL COMMENT '组织编码',
    org_name VARCHAR(128) NOT NULL COMMENT '组织名称（总部/大区/分公司/部门/门店）',
    org_type VARCHAR(32) NOT NULL COMMENT '组织类型：HQ/REGION/BRANCH/DEPT/STORE',
    region_code VARCHAR(32) NULL COMMENT '关联行政区划编码（大区/分公司辖区匹配用）',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=启用，DISABLED=停用',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_org_code (tenant_id, org_code, delete_token),
    KEY idx_tenant_tree_path (tenant_id, tree_path(128))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='租户内部组织树表（总部/大区/分公司/门店）';

CREATE TABLE iam_user (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL DEFAULT 0 COMMENT '租户 ID（0 表示平台超管）',
    user_type VARCHAR(16) NOT NULL COMMENT '账号类型：PLATFORM/HQ/PARTNER/PROMOTER/CUSTOMER',
    org_id BIGINT NULL COMMENT '所属内部组织 ID（HQ 账号必填）',
    partner_id BIGINT NULL COMMENT '所属外部伙伴 ID（PARTNER/PROMOTER 账号必填，逻辑关联 prm_partner.id）',
    is_partner_admin TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否伙伴管理员：0=普通业务员，1=伙伴管理员',
    username VARCHAR(64) NULL COMMENT '登录用户名（Web 端登录用）',
    password_hash VARCHAR(255) NULL COMMENT '密码哈希（严禁明文）',
    real_name VARCHAR(64) NULL COMMENT '姓名/昵称',
    avatar_url VARCHAR(512) NULL COMMENT '头像 URL',
    mobile_encrypted VARCHAR(512) NULL COMMENT '手机号（AES-GCM 密文）',
    mobile_hash CHAR(64) NULL COMMENT '手机号盲索引（带盐 HMAC-SHA256）',
    mobile_masked VARCHAR(32) NULL COMMENT '手机号（脱敏展示）',
    wx_open_id VARCHAR(128) NULL COMMENT '微信小程序 OpenID',
    wx_union_id VARCHAR(128) NULL COMMENT '微信生态 UnionID',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=启用，DISABLED=禁用',
    token_version INT NOT NULL DEFAULT 1 COMMENT '令牌版本号（改密/禁用/踢下线时自增）',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_username (tenant_id, username, delete_token),
    KEY idx_tenant_mobile_hash (tenant_id, mobile_hash),
    KEY idx_tenant_wx_openid (tenant_id, wx_open_id),
    KEY idx_tenant_partner (tenant_id, partner_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='统一用户账号表（支持五通道登录与小程序一端多视角）';

CREATE TABLE iam_role (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    role_code VARCHAR(64) NOT NULL COMMENT '角色编码',
    role_name VARCHAR(64) NOT NULL COMMENT '角色名称',
    data_scope VARCHAR(24) NOT NULL DEFAULT 'SELF' COMMENT '数据范围：ALL_TENANT/ORG_SUBTREE/PARTNER_TREE/PARTNER/SELF',
    permission_codes_json JSON NULL COMMENT '功能权限编码列表 JSON',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_role_code (tenant_id, role_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='RBAC 角色与数据权限范围表';

CREATE TABLE iam_user_role (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    user_id BIGINT NOT NULL COMMENT '账号 ID',
    role_id BIGINT NOT NULL COMMENT '角色 ID',
    scope_org_id BIGINT NULL COMMENT '可选附加授权辖区组织 ID',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_user_role (tenant_id, user_id, role_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='用户与角色关联表';

-- ----------------------------------------------------------------------------
-- 4. cc-approval（声明式多级审批引擎，3 张）
-- ----------------------------------------------------------------------------

CREATE TABLE apr_rule (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    biz_type VARCHAR(32) NOT NULL COMMENT '业务类型：LEAD_DISPUTE/PROJECT_REPORT/PRICE_OVERRIDE/ORDER_REFUND/PARTNER_ONBOARD/PARTNER_TERMINATE/WITHDRAWAL',
    rule_name VARCHAR(128) NOT NULL COMMENT '审批规则名称',
    condition_json JSON NULL COMMENT '触发条件 JSON（如金额阈值、折扣比例等）',
    nodes_json JSON NOT NULL COMMENT '审批节点定义 JSON（按角色/组织顺序多级审批）',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=启用，INACTIVE=停用',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_biz (tenant_id, biz_type, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='通用多级审批规则配置表';

CREATE TABLE apr_instance (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    instance_no VARCHAR(64) NOT NULL COMMENT '审批单号',
    rule_id BIGINT NOT NULL COMMENT '命中审批规则 ID',
    biz_type VARCHAR(32) NOT NULL COMMENT '业务类型',
    biz_id BIGINT NOT NULL COMMENT '业务单据 ID',
    applicant_user_id BIGINT NOT NULL COMMENT '发起人账号 ID',
    title VARCHAR(256) NOT NULL COMMENT '审批单标题',
    snapshot_json JSON NULL COMMENT '发起时业务摘要快照 JSON',
    current_step INT NOT NULL DEFAULT 1 COMMENT '当前审批步骤序号',
    status VARCHAR(16) NOT NULL DEFAULT 'PENDING' COMMENT '状态：PENDING=审批中，APPROVED=已通过，REJECTED=已驳回，CANCELLED=已撤回',
    decided_at DATETIME(3) NULL COMMENT '最终裁决时间',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_instance_no (tenant_id, instance_no),
    KEY idx_tenant_biz (tenant_id, biz_type, biz_id),
    KEY idx_tenant_status (tenant_id, status, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='审批实例表';

CREATE TABLE apr_task (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    instance_id BIGINT NOT NULL COMMENT '审批实例 ID',
    step_no INT NOT NULL COMMENT '节点序号',
    assignee_role_code VARCHAR(64) NULL COMMENT '候选审批角色编码',
    assignee_user_id BIGINT NULL COMMENT '指定或实际审批人 ID',
    status VARCHAR(16) NOT NULL DEFAULT 'PENDING' COMMENT '状态：PENDING=待处理，APPROVED=同意，REJECTED=驳回，SKIPPED=跳过',
    comment_text VARCHAR(512) NULL COMMENT '审批意见',
    handled_at DATETIME(3) NULL COMMENT '处理时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_instance (tenant_id, instance_id, step_no),
    KEY idx_tenant_assignee (tenant_id, assignee_user_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='审批节点待办任务表';

-- ----------------------------------------------------------------------------
-- 5. cc-master（通用主数据、商品目录与客户主档，9 张）
-- ----------------------------------------------------------------------------

CREATE TABLE mst_brand (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    brand_code VARCHAR(64) NOT NULL COMMENT '品牌编码',
    brand_name VARCHAR(128) NOT NULL COMMENT '品牌名称',
    logo_url VARCHAR(512) NULL COMMENT '品牌 Logo URL',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=启用，INACTIVE=停用',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_brand_code (tenant_id, brand_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='品牌主数据表';

CREATE TABLE mst_category (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    parent_id BIGINT NOT NULL DEFAULT 0 COMMENT '父分类 ID（0 表示顶级分类）',
    tree_path VARCHAR(512) NOT NULL COMMENT '物化路径（如 /0/101/102/，支持按任意父级类目汇总与分润覆盖）',
    category_code VARCHAR(64) NOT NULL COMMENT '分类编码',
    category_name VARCHAR(128) NOT NULL COMMENT '分类名称',
    sort_order INT NOT NULL DEFAULT 0 COMMENT '排序号',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=启用，INACTIVE=停用',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_cat_code (tenant_id, category_code, delete_token),
    KEY idx_tenant_tree_path (tenant_id, tree_path(128))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='多级商品分类树表';

CREATE TABLE mst_spu (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    brand_id BIGINT NULL COMMENT '品牌 ID',
    category_id BIGINT NULL COMMENT '商品分类 ID（逻辑关联 mst_category.id）',
    spu_code VARCHAR(64) NOT NULL COMMENT 'SPU 编码',
    spu_name VARCHAR(256) NOT NULL COMMENT '商品/产品名称',
    biz_line_tag VARCHAR(64) NULL COMMENT '租户自定义业务线/场景标签',
    trade_mode VARCHAR(32) NOT NULL DEFAULT 'DIRECT_PAY' COMMENT '默认交易模式：DIRECT_PAY=全款直购，DEPOSIT_CORP_TRANSFER=定金锁单对公核销',
    summary VARCHAR(512) NULL COMMENT '卖点简介',
    media_json JSON NULL COMMENT '主图/视频/详情图文与展示案例 JSON',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：DRAFT/ACTIVE/INACTIVE',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_spu_code (tenant_id, spu_code, delete_token),
    KEY idx_tenant_cat (tenant_id, category_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='标准产品单元（SPU）主表';

CREATE TABLE mst_sku (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    spu_id BIGINT NOT NULL COMMENT '所属 SPU ID',
    sku_code VARCHAR(64) NOT NULL COMMENT 'SKU 编码',
    sku_name VARCHAR(256) NOT NULL COMMENT 'SKU 规格名称（组合商品即为套餐/方案名称）',
    sku_type VARCHAR(24) NOT NULL DEFAULT 'SINGLE' COMMENT 'SKU 类型：SINGLE=单品，BUNDLE=固定组合装，CONFIGURABLE_BUNDLE=可选配组合方案，CONSUMABLE=包材耗材',
    pricing_mode VARCHAR(24) NOT NULL DEFAULT 'FIXED_PRICE' COMMENT '组合定价模式：FIXED_PRICE=一口价，SUM_COMPONENTS=子项汇总价（单品默认 FIXED_PRICE）',
    spec_json JSON NULL COMMENT '规格属性 JSON',
    base_unit VARCHAR(32) NOT NULL DEFAULT '件' COMMENT '最小库存计量单位（件/台/套/瓶/盒）',
    barcode VARCHAR(64) NULL COMMENT '主条码（多码与箱规换算见 mst_sku_barcode）',
    ref_cost_cents BIGINT NOT NULL DEFAULT 0 COMMENT '参考成本价（分，毛利估算与退货降级参考）',
    guide_price_cents BIGINT NOT NULL DEFAULT 0 COMMENT '官方指导价（分）',
    floor_price_cents BIGINT NOT NULL DEFAULT 0 COMMENT '全渠道控价红线（分，低于此价须走特价审批）',
    deposit_cents BIGINT NOT NULL DEFAULT 0 COMMENT '默认定金金额（分，DEPOSIT_CORP_TRANSFER 模式使用）',
    track_mode VARCHAR(16) NOT NULL DEFAULT 'QTY' COMMENT '库存追踪维度：NONE=不控库存，QTY=普通数量，BATCH=批次效期，SERIAL=序列号一物一码（组合装按子项追踪）',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=在售，INACTIVE=停售',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_sku_code (tenant_id, sku_code, delete_token),
    KEY idx_tenant_spu (tenant_id, spu_id),
    KEY idx_tenant_type (tenant_id, sku_type, status),
    KEY idx_tenant_barcode (tenant_id, barcode)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='统一 SKU 主表（单品/固定组合装/可选配组合方案/耗材一等公民）';

CREATE TABLE mst_sku_barcode (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    sku_id BIGINT NOT NULL COMMENT '所属 SKU ID',
    barcode VARCHAR(64) NOT NULL COMMENT '商品条码或外箱码（支持一物多码）',
    unit_name VARCHAR(32) NOT NULL COMMENT '包装单位名称（如 瓶/箱/托）',
    unit_qty INT NOT NULL DEFAULT 1 COMMENT '换算为最小库存单位的数量（如 1 箱 = 24 件）',
    is_primary TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否主条码：0=否，1=是',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_barcode (tenant_id, barcode, delete_token),
    KEY idx_tenant_sku (tenant_id, sku_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='SKU 一物多码与箱规换算表（库存统一存最小单位）';

CREATE TABLE mst_sku_bundle_item (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    bundle_sku_id BIGINT NOT NULL COMMENT '父组合 SKU ID（要求 sku_type 为 BUNDLE 或 CONFIGURABLE_BUNDLE）',
    child_sku_id BIGINT NOT NULL COMMENT '子单品 SKU ID（强约束 1 层 BOM：子项仅允许 SINGLE，禁止组合套组合）',
    group_code VARCHAR(32) NOT NULL DEFAULT 'DEFAULT' COMMENT '选配分组编码（固定套装使用 DEFAULT）',
    group_name VARCHAR(64) NOT NULL DEFAULT '标准配置' COMMENT '选配分组名称',
    select_mode VARCHAR(24) NOT NULL DEFAULT 'FIXED' COMMENT '选配规则：FIXED=固定必含，REQUIRED_SINGLE=组内必选一，OPTIONAL_SINGLE=可选单选，OPTIONAL_MULTI=可选多选',
    qty DECIMAL(12,3) NOT NULL DEFAULT 1.000 COMMENT '每套包含子 SKU 数量',
    is_default TINYINT(1) NOT NULL DEFAULT 1 COMMENT '是否默认选中项：0=否，1=是',
    delta_price_cents BIGINT NOT NULL DEFAULT 0 COMMENT '选配加价/减价（分，可正可负）',
    alloc_weight_cents BIGINT NOT NULL DEFAULT 0 COMMENT '组合装金额分摊基准权重（分，供 MoneyAllocator 最大余数法分摊用）',
    sort_order INT NOT NULL DEFAULT 0 COMMENT '组内展示排序',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_bundle_group_child (tenant_id, bundle_sku_id, group_code, child_sku_id, delete_token),
    KEY idx_tenant_child_sku (tenant_id, child_sku_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='组合商品 1 层 BOM 配比与选配规则表（兼顾固定套装与可选配方案）';

CREATE TABLE mst_customer (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    customer_no VARCHAR(64) NOT NULL COMMENT '客户编号',
    customer_name VARCHAR(128) NOT NULL COMMENT '客户名称（企业全称或个人姓名）',
    normalized_name VARCHAR(128) NOT NULL COMMENT '归一化客户名称（去空格与常见后缀，用于多联系人疑似撞单查重预警）',
    customer_type VARCHAR(16) NOT NULL DEFAULT 'ORG' COMMENT '客户类型：ORG=组织/企业，INDIVIDUAL=个人',
    ownership_mode VARCHAR(24) NOT NULL DEFAULT 'EXCLUSIVE_PARTNER' COMMENT '归属权限模式：EXCLUSIVE_PARTNER=专属渠道客户，SHARED_KEY_ACCOUNT=共享行业大客户（不锁单一渠道）',
    lifecycle_status VARCHAR(16) NOT NULL DEFAULT 'PROSPECT' COMMENT '客户生命周期：PROSPECT=未成交潜客(受公海回收约束)，DEAL_CUSTOMER=已成交老客(永不掉公海)',
    pool_status VARCHAR(16) NOT NULL DEFAULT 'PRIVATE' COMMENT '潜客公私海状态：PRIVATE=私海，PUBLIC=公海（仅 PROSPECT 生效）',
    credit_code VARCHAR(64) NULL COMMENT '统一社会信用代码（企业强查重辅助）',
    industry_tag VARCHAR(64) NULL COMMENT '行业/客群标签（租户自定义）',
    region_code VARCHAR(32) NULL COMMENT '所在行政区划编码',
    address VARCHAR(256) NULL COMMENT '详细地址',
    first_source_type VARCHAR(32) NULL COMMENT '首次获客来源类型（不可覆盖）',
    first_channel_id BIGINT NULL COMMENT '首次获客渠道 ID（不可覆盖）',
    first_campaign_id BIGINT NULL COMMENT '首次获客活动 ID（不可覆盖）',
    first_partner_id BIGINT NULL COMMENT '首次触达渠道商 ID（不可覆盖）',
    first_promoter_id BIGINT NULL COMMENT '首次触达推广方 ID（不可覆盖）',
    owner_partner_id BIGINT NULL COMMENT '当前归属渠道商 ID',
    owner_user_id BIGINT NULL COMMENT '当前跟进负责人账号 ID',
    protect_until DATETIME(3) NULL COMMENT '当前归属保护期截止时间',
    last_follow_at DATETIME(3) NULL COMMENT '最近跟进时间',
    last_order_at DATETIME(3) NULL COMMENT '最近成交时间',
    do_not_disturb TINYINT(1) NOT NULL DEFAULT 0 COMMENT '免打扰标记：0=否，1=是',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_customer_no (tenant_id, customer_no, delete_token),
    KEY idx_tenant_norm_name (tenant_id, normalized_name),
    KEY idx_tenant_credit_code (tenant_id, credit_code),
    KEY idx_tenant_owner (tenant_id, owner_partner_id, owner_user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='租户共享客户唯一主档表';

CREATE TABLE mst_contact (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    customer_id BIGINT NOT NULL COMMENT '所属客户 ID',
    contact_name VARCHAR(64) NOT NULL COMMENT '联系人姓名',
    role_tag VARCHAR(32) NULL COMMENT '角色标签（决策人/采购/技术/财务）',
    mobile_encrypted VARCHAR(512) NULL COMMENT '手机号（AES-GCM 密文）',
    mobile_hash CHAR(64) NULL COMMENT '手机号盲索引（带盐 HMAC-SHA256，查重用）',
    mobile_masked VARCHAR(32) NULL COMMENT '手机号（脱敏展示）',
    is_primary TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否主联系人：0=否，1=是',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_customer (tenant_id, customer_id),
    KEY idx_tenant_mobile_hash (tenant_id, mobile_hash)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='客户联系人表';

CREATE TABLE mst_file_object (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    biz_type VARCHAR(32) NOT NULL COMMENT '业务类型（PAYMENT_VOUCHER/CONTRACT/DISPUTE/MEDIA/ATTACHMENT）',
    bucket_name VARCHAR(64) NOT NULL COMMENT '对象存储桶名',
    object_key VARCHAR(512) NOT NULL COMMENT '对象键路径',
    file_name VARCHAR(256) NOT NULL COMMENT '原始文件名',
    content_type VARCHAR(128) NULL COMMENT 'MIME 类型',
    file_size BIGINT NOT NULL DEFAULT 0 COMMENT '文件字节大小',
    uploader_user_id BIGINT NULL COMMENT '上传人账号 ID',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_biz (tenant_id, biz_type, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='私有对象存储文件登记表';

-- ----------------------------------------------------------------------------
-- 6. cc-prm（多级渠道伙伴与推广方，5 张）
-- ----------------------------------------------------------------------------

CREATE TABLE prm_partner_level (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    level_code VARCHAR(32) NOT NULL COMMENT '等级编码',
    level_name VARCHAR(64) NOT NULL COMMENT '等级名称（如铜牌/银牌/金牌/核心代理）',
    level_rank INT NOT NULL COMMENT '等级权重序号（数值越大等级越高，用于极差判断）',
    upgrade_threshold_cents BIGINT NOT NULL DEFAULT 0 COMMENT '自动晋升累计成交额门槛（分）',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_level_code (tenant_id, level_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='渠道伙伴等级体系表';

CREATE TABLE prm_partner (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    partner_no VARCHAR(64) NOT NULL COMMENT '伙伴编号',
    partner_type VARCHAR(16) NOT NULL COMMENT '伙伴类型：DEALER=经销商/代理商，PROMOTER=推广方/KOL/KOC',
    partner_name VARCHAR(128) NOT NULL COMMENT '伙伴名称（公司名或达人名称）',
    parent_id BIGINT NOT NULL DEFAULT 0 COMMENT '上级伙伴 ID（0 表示总部直属）',
    tree_path VARCHAR(512) NOT NULL COMMENT '物化路径（如 /0/2001/2005/，防环移线与多级分润用）',
    tree_depth INT NOT NULL DEFAULT 1 COMMENT '层级深度（1 表示一级直属）',
    level_id BIGINT NULL COMMENT '伙伴等级 ID（逻辑关联 prm_partner_level.id）',
    org_id BIGINT NULL COMMENT '归属内部管辖大区/部门 ID',
    region_code VARCHAR(32) NULL COMMENT '覆盖行政区划编码',
    stage VARCHAR(16) NOT NULL DEFAULT 'ONBOARDING' COMMENT '生命周期阶段：LEAD=开发中，ONBOARDING=准入审批中，ACTIVE=已签约，SUSPENDED=冻结，TERMINATED=已清退',
    tags_json JSON NULL COMMENT '渠道背景与行业标签 JSON（租户自定义）',
    bd_user_id BIGINT NULL COMMENT '总部渠道开发负责人 ID',
    score_decimal DECIMAL(6,2) NULL COMMENT '承接转化综合评分（田忌赛马评价）',
    activated_at DATETIME(3) NULL COMMENT '正式签约激活时间',
    terminated_at DATETIME(3) NULL COMMENT '清退时间',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_partner_no (tenant_id, partner_no, delete_token),
    KEY idx_tenant_tree_path (tenant_id, tree_path(128)),
    KEY idx_tenant_type_stage (tenant_id, partner_type, stage),
    KEY idx_tenant_region (tenant_id, region_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='渠道伙伴与推广方主档表（支持多级物化路径树）';

CREATE TABLE prm_partner_move_log (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    partner_id BIGINT NOT NULL COMMENT '变更伙伴 ID',
    change_type VARCHAR(16) NOT NULL COMMENT '变更类型：MOVE_PARENT=移线，TERMINATE_PROMOTE=清退下级上移',
    old_parent_id BIGINT NOT NULL COMMENT '原上级伙伴 ID',
    new_parent_id BIGINT NOT NULL COMMENT '新上级伙伴 ID',
    old_tree_path VARCHAR(512) NOT NULL COMMENT '原物化路径',
    new_tree_path VARCHAR(512) NOT NULL COMMENT '新物化路径',
    operator_user_id BIGINT NOT NULL COMMENT '操作人账号 ID',
    reason VARCHAR(512) NULL COMMENT '变更原因',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_partner (tenant_id, partner_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='伙伴层级移线与清退变更历史表（只追加不可删除）';

CREATE TABLE prm_qr_code (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    partner_id BIGINT NOT NULL COMMENT '所属伙伴/推广方 ID',
    event_id BIGINT NULL COMMENT '关联线下活动 ID（活动签到码时填写）',
    scene_code VARCHAR(32) NOT NULL COMMENT '全局唯一小程序码 scene 溯源参数',
    qr_type VARCHAR(24) NOT NULL COMMENT '二维码类型：PARTNER_MAIN/PROMOTER_LINK/EVENT_CHECKIN',
    target_path VARCHAR(256) NOT NULL COMMENT '落地页面路径',
    qr_image_url VARCHAR(512) NULL COMMENT '已生成二维码图片 URL',
    scan_count BIGINT NOT NULL DEFAULT 0 COMMENT '累计扫码次数',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=有效，DISABLED=停用',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_scene_code (scene_code),
    KEY idx_tenant_partner (tenant_id, partner_id, qr_type)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='一商一码全域溯源二维码表';

CREATE TABLE prm_event (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    event_code VARCHAR(64) NOT NULL COMMENT '活动编码',
    event_name VARCHAR(128) NOT NULL COMMENT '活动名称（新品发布会/经销商大会/展会）',
    region_code VARCHAR(32) NULL COMMENT '举办地区编码',
    start_at DATETIME(3) NOT NULL COMMENT '开始时间',
    end_at DATETIME(3) NOT NULL COMMENT '结束时间',
    checkin_count INT NOT NULL DEFAULT 0 COMMENT '签到人数',
    lead_count INT NOT NULL DEFAULT 0 COMMENT '产出线索数',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：DRAFT/ACTIVE/ENDED',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_event_code (tenant_id, event_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='线下推广会与发布会活动表';

-- ----------------------------------------------------------------------------
-- 7. cc-crm（全域获客、公海池与双轨商机，11 张）
-- ----------------------------------------------------------------------------

CREATE TABLE crm_channel (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    parent_id BIGINT NOT NULL DEFAULT 0 COMMENT '上级渠道 ID（支持二级分类）',
    channel_level TINYINT NOT NULL DEFAULT 1 COMMENT '层级：1=一级渠道，2=二级渠道',
    channel_code VARCHAR(64) NOT NULL COMMENT '渠道编码',
    channel_name VARCHAR(64) NOT NULL COMMENT '渠道名称（短视频/垂媒/展会/转介绍/推广方）',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE/INACTIVE',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_channel_code (tenant_id, channel_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='二级获客渠道分类表';

CREATE TABLE crm_campaign (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    channel_id BIGINT NOT NULL COMMENT '所属获客渠道 ID',
    campaign_code VARCHAR(64) NOT NULL COMMENT '市场活动编码',
    campaign_name VARCHAR(128) NOT NULL COMMENT '市场投放活动名称',
    budget_cents BIGINT NOT NULL DEFAULT 0 COMMENT '预算金额（分）',
    actual_cost_cents BIGINT NOT NULL DEFAULT 0 COMMENT '实际投放花费（分，用于 CPL/CAC 核算）',
    start_at DATETIME(3) NOT NULL COMMENT '活动开始时间',
    end_at DATETIME(3) NOT NULL COMMENT '活动结束时间',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：DRAFT/ACTIVE/ENDED',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_campaign_code (tenant_id, campaign_code, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='市场投放活动与成本表';

CREATE TABLE crm_lead (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    lead_no VARCHAR(64) NOT NULL COMMENT '线索编号',
    customer_name VARCHAR(128) NOT NULL COMMENT '意向客户名称',
    normalized_name VARCHAR(128) NOT NULL COMMENT '归一化客户名称（多联系人疑似撞单预警用）',
    contact_name VARCHAR(64) NULL COMMENT '联系人姓名',
    mobile_encrypted VARCHAR(512) NULL COMMENT '手机号（AES-GCM 密文）',
    mobile_hash CHAR(64) NULL COMMENT '手机号盲索引（查重防撞单核心索引）',
    mobile_masked VARCHAR(32) NULL COMMENT '手机号（脱敏展示）',
    region_code VARCHAR(32) NULL COMMENT '客户所在行政区划编码',
    industry_tag VARCHAR(64) NULL COMMENT '行业/客群标签',
    intent_level VARCHAR(8) NOT NULL DEFAULT 'B' COMMENT '意向等级：H/A/B/C',
    source_type VARCHAR(32) NOT NULL COMMENT '来源类型：HQ_AD/PROMOTER_QR/PARTNER_QR/PARTNER_MANUAL/MALL_ORGANIC',
    source_channel_id BIGINT NULL COMMENT '来源获客渠道 ID',
    source_campaign_id BIGINT NULL COMMENT '来源市场活动 ID',
    source_qr_id BIGINT NULL COMMENT '来源一商一码 ID',
    source_promoter_id BIGINT NULL COMMENT '来源推广方（KOL）ID',
    pool_status VARCHAR(16) NOT NULL DEFAULT 'PUBLIC' COMMENT '公私海状态：PUBLIC=公海池，PRIVATE=私海跟进中',
    owner_partner_id BIGINT NULL COMMENT '当前归属渠道商 ID',
    owner_user_id BIGINT NULL COMMENT '当前跟进人账号 ID',
    claimed_at DATETIME(3) NULL COMMENT '最近领取/分配时间',
    protect_until DATETIME(3) NULL COMMENT '保护期截止时间',
    last_follow_at DATETIME(3) NULL COMMENT '最近跟进时间',
    next_follow_at DATETIME(3) NULL COMMENT '下次计划跟进时间',
    last_dropped_partner_id BIGINT NULL COMMENT '上次掉回公海的渠道商 ID（冷却期校验用）',
    last_dropped_at DATETIME(3) NULL COMMENT '上次掉回公海时间',
    recycle_warned_at DATETIME(3) NULL COMMENT '本轮保护期已发送即将掉公海预警时间（防重复轰炸）',
    is_valid_lead TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否经审核确认的有效线索：0=未确认，1=有效（防刷推广方线索费门禁）',
    validated_at DATETIME(3) NULL COMMENT '有效线索审核确认时间',
    status VARCHAR(16) NOT NULL DEFAULT 'NEW' COMMENT '线索状态：NEW/FOLLOWING/CONVERTED/LOST',
    converted_customer_id BIGINT NULL COMMENT '转化后客户主档 ID',
    converted_project_id BIGINT NULL COMMENT '转化后项目商机 ID（慢轨时有值）',
    lost_reason VARCHAR(256) NULL COMMENT '战败/关闭原因',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号（防公海并发抢单冲突）',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_lead_no (tenant_id, lead_no, delete_token),
    KEY idx_tenant_mobile_hash (tenant_id, mobile_hash),
    KEY idx_tenant_norm_name (tenant_id, normalized_name),
    KEY idx_tenant_pool_region (tenant_id, pool_status, region_code, created_at),
    KEY idx_tenant_owner (tenant_id, owner_partner_id, owner_user_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='销售线索与公海池主表';

CREATE TABLE crm_touch_log (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    lead_id BIGINT NULL COMMENT '命中线索 ID',
    customer_id BIGINT NULL COMMENT '命中客户 ID',
    touch_partner_id BIGINT NOT NULL COMMENT '触发冲突触达的渠道商/推广方 ID',
    touch_user_id BIGINT NULL COMMENT '触发触达的业务员 ID',
    touch_type VARCHAR(24) NOT NULL COMMENT '触达类型：QR_SCAN=扫码留资，MANUAL_INPUT=手工录入查重命中',
    source_qr_id BIGINT NULL COMMENT '关联二维码 ID',
    remark VARCHAR(512) NULL COMMENT '触达上下文说明',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '触达时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_lead (tenant_id, lead_id, created_at),
    KEY idx_tenant_customer (tenant_id, customer_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='归属冲突触达日志表（保原归属并记录触达证据，只追加不可删除）';

CREATE TABLE crm_dispute_ticket (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    ticket_no VARCHAR(64) NOT NULL COMMENT '仲裁单号',
    lead_id BIGINT NULL COMMENT '争议线索 ID',
    customer_id BIGINT NULL COMMENT '争议客户 ID',
    applicant_partner_id BIGINT NOT NULL COMMENT '申诉方渠道商 ID',
    applicant_user_id BIGINT NOT NULL COMMENT '申诉人账号 ID',
    current_partner_id BIGINT NOT NULL COMMENT '当前原归属渠道商 ID',
    evidence_json JSON NULL COMMENT '证据链 JSON（触达日志 ID、截图文件 ID 等）',
    reason VARCHAR(512) NOT NULL COMMENT '申诉理由',
    approval_instance_id BIGINT NULL COMMENT '关联审批实例 ID（逻辑关联 apr_instance.id）',
    status VARCHAR(16) NOT NULL DEFAULT 'PENDING' COMMENT '仲裁状态：PENDING=审理中，APPROVED=判归申诉方，REJECTED=维持原归属',
    decided_at DATETIME(3) NULL COMMENT '裁决时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_ticket_no (tenant_id, ticket_no),
    KEY idx_tenant_status (tenant_id, status, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='客户与线索归属争议仲裁工单表';

CREATE TABLE crm_project (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    project_no VARCHAR(64) NOT NULL COMMENT '项目/商机编号',
    customer_id BIGINT NOT NULL COMMENT '关联客户主档 ID',
    contact_id BIGINT NULL COMMENT '主联系人 ID',
    project_name VARCHAR(256) NOT NULL COMMENT '项目/商机名称',
    compete_mode VARCHAR(16) NOT NULL DEFAULT 'EXCLUSIVE' COMMENT '竞争模式（项目粒度可配）：EXCLUSIVE=排他锁定，RACING=多方赛马',
    stage_code VARCHAR(32) NOT NULL DEFAULT 'QUALIFYING' COMMENT '商机阶段编码（租户漏斗可配）',
    amount_cents BIGINT NOT NULL DEFAULT 0 COMMENT '预计成交金额（分）',
    expected_close_date DATE NULL COMMENT '预计成交日期',
    owner_partner_id BIGINT NULL COMMENT '主归属渠道商 ID（排他模式报备商或赛马赢单商）',
    owner_user_id BIGINT NULL COMMENT '主跟进人账号 ID',
    source_lead_id BIGINT NULL COMMENT '来源线索 ID',
    source_promoter_id BIGINT NULL COMMENT '来源推广方 ID',
    approval_instance_id BIGINT NULL COMMENT '项目报备审批实例 ID',
    status VARCHAR(16) NOT NULL DEFAULT 'OPEN' COMMENT '状态：PENDING_APPROVAL/OPEN/WON/LOST',
    won_order_id BIGINT NULL COMMENT '赢单关联订单 ID',
    won_at DATETIME(3) NULL COMMENT '赢单时间',
    lost_reason VARCHAR(256) NULL COMMENT '输单原因',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_project_no (tenant_id, project_no, delete_token),
    KEY idx_tenant_customer (tenant_id, customer_id, status),
    KEY idx_tenant_owner (tenant_id, owner_partner_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='项目商机报备主表（支持排他与多方赛马）';

CREATE TABLE crm_project_item (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    project_id BIGINT NOT NULL COMMENT '所属项目商机 ID',
    sku_id BIGINT NULL COMMENT '关联 SKU ID（单品或组合 SKU 统一用 sku_id；非标定制品立项前允许为空）',
    selected_components_json JSON NULL COMMENT '可选配组合 SKU 的选中子项配置 JSON',
    item_name VARCHAR(256) NOT NULL COMMENT '意向品名/方案名',
    spec_desc VARCHAR(512) NULL COMMENT '规格参数描述',
    qty DECIMAL(12,3) NOT NULL DEFAULT 1.000 COMMENT '预计数量',
    target_price_cents BIGINT NULL COMMENT '目标单价（分）',
    attachments_json JSON NULL COMMENT '图纸/技术规格附件文件 ID 列表 JSON',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_project (tenant_id, project_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='项目商机意向明细表（兼容标品、组合商品与非标定制）';

CREATE TABLE crm_project_participant (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    project_id BIGINT NOT NULL COMMENT '所属赛马项目 ID',
    partner_id BIGINT NOT NULL COMMENT '参与赛马的渠道商 ID',
    owner_user_id BIGINT NOT NULL COMMENT '该渠道商跟进人账号 ID',
    quote_cents BIGINT NULL COMMENT '该参与方独立报价（分，互相不可见）',
    status VARCHAR(24) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE=赛马跟进中，WON=率先锁单赢单，LOST_TO_COMPETITOR=他方赢单关闭，WITHDRAWN=主动退出',
    joined_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '加入赛马时间',
    closed_at DATETIME(3) NULL COMMENT '结束时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_project_partner (tenant_id, project_id, partner_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='多方赛马项目参与者隔离表';

CREATE TABLE crm_follow_up (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    biz_type VARCHAR(16) NOT NULL COMMENT '挂接对象类型：LEAD/CUSTOMER/PROJECT',
    biz_id BIGINT NOT NULL COMMENT '挂接对象 ID',
    partner_id BIGINT NOT NULL DEFAULT 0 COMMENT '跟进人所属渠道商 ID（0 表示总部员工；共享大客户与赛马项目下强制按 partner_id 隔离）',
    user_id BIGINT NOT NULL COMMENT '跟进人账号 ID',
    follow_type VARCHAR(16) NOT NULL COMMENT '跟进方式：PHONE/WECHAT/VISIT/MEETING/DEMO',
    follow_at DATETIME(3) NOT NULL COMMENT '实际跟进/拜访发生时间（区别于系统录入时间）',
    content VARCHAR(2000) NOT NULL COMMENT '跟进记录正文',
    attachments_json JSON NULL COMMENT '附件/现场照片文件 ID 列表 JSON',
    next_follow_at DATETIME(3) NULL COMMENT '下次计划跟进时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_biz (tenant_id, biz_type, biz_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='统一跟进时间轴表';

CREATE TABLE crm_member (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    biz_type VARCHAR(16) NOT NULL COMMENT '对象类型：LEAD/CUSTOMER/PROJECT',
    biz_id BIGINT NOT NULL COMMENT '对象 ID',
    user_id BIGINT NOT NULL COMMENT '协作人账号 ID',
    member_role VARCHAR(16) NOT NULL DEFAULT 'VIEWER' COMMENT '协作权限：OWNER/EDITOR/VIEWER',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_biz_user (tenant_id, biz_type, biz_id, user_id),
    KEY idx_tenant_user (tenant_id, user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='记录级跨部门/跨区协作人权限表';

CREATE TABLE crm_pool_rule (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    rule_name VARCHAR(128) NOT NULL COMMENT '公海规则名称',
    max_hold_per_user INT NOT NULL DEFAULT 30 COMMENT '单业务员公海领取最大保有量',
    max_hold_per_partner INT NOT NULL DEFAULT 100 COMMENT '单渠道商最大保有量',
    no_follow_recycle_days INT NOT NULL DEFAULT 7 COMMENT '超 N 天未写跟进自动回收公海',
    no_deal_recycle_days INT NOT NULL DEFAULT 90 COMMENT '超 M 天未锁单自动回收公海',
    reclaim_cooldown_days INT NOT NULL DEFAULT 7 COMMENT '掉回公海后 X 天内原渠道禁止重领',
    warn_before_days INT NOT NULL DEFAULT 2 COMMENT '掉公海前提前预警天数',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：ACTIVE/INACTIVE',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_status (tenant_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='公海池领取上限与自动回收规则表';

-- ----------------------------------------------------------------------------
-- 8. cc-order（双轨订单与逆向退单，4 张）
-- ----------------------------------------------------------------------------

CREATE TABLE ord_order (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    order_no VARCHAR(64) NOT NULL COMMENT '订单号',
    trade_mode VARCHAR(32) NOT NULL COMMENT '交易模式：DIRECT_PAY=全款直购，DEPOSIT_CORP_TRANSFER=定金锁单对公核销',
    customer_id BIGINT NOT NULL COMMENT '客户主档 ID',
    customer_user_id BIGINT NULL COMMENT '下单客户账号 ID（小程序下单时填写）',
    project_id BIGINT NULL COMMENT '关联项目商机 ID（慢轨时填写）',
    partner_id BIGINT NULL COMMENT '归属渠道商 ID',
    sales_user_id BIGINT NULL COMMENT '归属跟进业务员 ID',
    promoter_id BIGINT NULL COMMENT '归属推广方（KOL）ID',
    total_amount_cents BIGINT NOT NULL COMMENT '订单商品总金额（分，不含运费）',
    freight_cents BIGINT NOT NULL DEFAULT 0 COMMENT '运费金额（分，不参与分润基数）',
    payable_amount_cents BIGINT NOT NULL COMMENT '订单应付总金额（分）',
    deposit_cents BIGINT NOT NULL DEFAULT 0 COMMENT '应付定金金额（分）',
    paid_amount_cents BIGINT NOT NULL DEFAULT 0 COMMENT '累计已确认实收金额（分，支持分批对公打款与定金抵扣）',
    deposit_handle_mode VARCHAR(24) NOT NULL DEFAULT 'REFUND_ON_CORP_PAID' COMMENT '定金处置方式：REFUND_ON_CORP_PAID=对公全款后原路退定，DEDUCT_AS_PAYMENT=定金直接抵扣货款',
    price_approval_instance_id BIGINT NULL COMMENT '破控价特价审批实例 ID（低于控价红线时必填）',
    quote_expire_at DATETIME(3) NULL COMMENT '报价/特价锁价有效期截止时间',
    status VARCHAR(24) NOT NULL COMMENT '状态：DRAFT/PENDING_PRICE_APPROVAL/PENDING_PAY/LOCKED/CORP_PAID/DEPOSIT_REFUNDED/DELIVERED/COMPLETED/REFUNDING/CANCELLED',
    has_reverse_hold TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否存在处理中逆向单挂起结算：0=否，1=是',
    locked_at DATETIME(3) NULL COMMENT '锁单/支付成功时间',
    corp_paid_at DATETIME(3) NULL COMMENT '对公收款收齐核销时间',
    deposit_refunded_at DATETIME(3) NULL COMMENT '定金原路退还完成时间',
    delivered_at DATETIME(3) NULL COMMENT '交付验收完成时间',
    settled_at DATETIME(3) NULL COMMENT '过售后期正式完结结算时间',
    cancelled_at DATETIME(3) NULL COMMENT '取消时间',
    remark VARCHAR(512) NULL COMMENT '订单备注',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号（防支付回调/核销/取消并发状态错乱）',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_order_no (tenant_id, order_no),
    KEY idx_tenant_partner_status (tenant_id, partner_id, status, created_at),
    KEY idx_tenant_customer (tenant_id, customer_id, created_at),
    KEY idx_tenant_settle_scan (tenant_id, status, has_reverse_hold, delivered_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='通用双轨主订单表';

CREATE TABLE ord_order_item (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    order_id BIGINT NOT NULL COMMENT '主订单 ID',
    line_no INT NOT NULL COMMENT '订单行号',
    parent_item_id BIGINT NULL COMMENT '父订单行 ID（组合商品展开的子行指向父行，普通单品行与父行为 NULL）',
    is_bundle_parent TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否组合商品父展示行：0=叶子行(参与分润/退款/扣库)，1=父展示行(不重复计佣/扣库)',
    item_type VARCHAR(24) NOT NULL DEFAULT 'SKU' COMMENT '行类型：SKU=普通单品，BUNDLE=组合父行，BUNDLE_COMPONENT=组合展开子行，CUSTOM=非标定制项',
    sku_id BIGINT NULL COMMENT '商品 SKU ID（单品或组合 SKU 统一引用 mst_sku.id）',
    source_bundle_sku_id BIGINT NULL COMMENT '来源组合 SKU ID（BUNDLE_COMPONENT 子行填写，1 跳溯源原套餐）',
    bundle_bom_snapshot_json JSON NULL COMMENT '建单瞬间固化的组合 BOM 配比与分摊权重快照 JSON（PENDING_PAY 创建时写入，永不覆盖）',
    item_code VARCHAR(64) NULL COMMENT '商品/方案编码快照',
    item_name VARCHAR(256) NOT NULL COMMENT '商品/方案名称快照',
    spec_desc VARCHAR(512) NULL COMMENT '规格描述快照',
    qty DECIMAL(12,3) NOT NULL DEFAULT 1.000 COMMENT '购买数量',
    unit_price_cents BIGINT NOT NULL COMMENT '成交单价（分）',
    floor_price_cents BIGINT NOT NULL DEFAULT 0 COMMENT '下单时控价红线（分）',
    line_paid_cents BIGINT NOT NULL COMMENT '订单行实付金额（分；组合子行由 MoneyAllocator 最大余数法分摊且总和严格等于父行）',
    refunded_cents BIGINT NOT NULL DEFAULT 0 COMMENT '该行累计已退金额（分）',
    is_gift TINYINT(1) NOT NULL DEFAULT 0 COMMENT '是否赠品行：0=否，1=是（实付为 0 但二期照常计提商品成本）',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    KEY idx_tenant_order (tenant_id, order_id, line_no),
    KEY idx_tenant_parent (tenant_id, parent_item_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='订单行明细表（支持组合商品父子行自动展开，叶子行为分润/部分退款/扣库最小粒度）';

CREATE TABLE ord_order_snapshot (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    order_id BIGINT NOT NULL COMMENT '主订单 ID',
    attribution_chain_json JSON NOT NULL COMMENT '锁单瞬间归属伙伴与物化路径上级链及推广方快照 JSON',
    pricing_snapshot_json JSON NOT NULL COMMENT '锁单瞬间商品/方案价格与控价版本快照 JSON',
    commission_rule_snapshot_json JSON NOT NULL COMMENT '锁单瞬间适用分润规则版本快照 JSON',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '快照固化时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_order (tenant_id, order_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='订单锁单不可变快照表（隔离后续移线/调级/调价影响，只追加不可修改）';

CREATE TABLE ord_reverse_order (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    reverse_no VARCHAR(64) NOT NULL COMMENT '逆向退单号',
    order_id BIGINT NOT NULL COMMENT '原主订单 ID',
    order_item_id BIGINT NULL COMMENT '指定退款订单行 ID（NULL 表示整单或按实付占比分摊）',
    refund_amount_cents BIGINT NOT NULL COMMENT '申请退款金额（分）',
    reason VARCHAR(512) NOT NULL COMMENT '退款/退单原因',
    approval_instance_id BIGINT NULL COMMENT '退单审批实例 ID',
    status VARCHAR(16) NOT NULL DEFAULT 'PROCESSING' COMMENT '逆向三态：PROCESSING=处理中(挂起结算)，REFUNDED=已退款(触发冲正)，CLOSED=驳回关闭(解除挂起)',
    refunded_at DATETIME(3) NULL COMMENT '退款完成时间',
    closed_at DATETIME(3) NULL COMMENT '驳回关闭时间',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_reverse_no (tenant_id, reverse_no),
    KEY idx_tenant_order (tenant_id, order_id, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='逆向退单与退款申请表';

-- ----------------------------------------------------------------------------
-- 9. cc-finance（业务财务与对公核销流水，1 张 MVP 核心表）
-- ----------------------------------------------------------------------------

CREATE TABLE fin_payment_record (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    payment_no VARCHAR(64) NOT NULL COMMENT '资金流水单号',
    order_id BIGINT NOT NULL COMMENT '关联订单 ID',
    pay_type VARCHAR(24) NOT NULL COMMENT '资金类型：WECHAT_DEPOSIT=微信定金，WECHAT_FULL=微信全款，CORP_TRANSFER=线下对公转账，WECHAT_REFUND=微信原路退定/退款',
    direction VARCHAR(8) NOT NULL COMMENT '资金方向：IN=收款，OUT=退款',
    amount_cents BIGINT NOT NULL COMMENT '发生金额（分，恒为正）',
    idempotency_key VARCHAR(128) NOT NULL COMMENT '支付/退款幂等键（防重复支付与重复退定）',
    origin_payment_id BIGINT NULL COMMENT '原路退款关联的原收款流水 ID',
    third_party_no VARCHAR(128) NULL COMMENT '三方支付流水号或银行回单流水号',
    payer_name VARCHAR(128) NULL COMMENT '打款户名（对公转账必填）',
    voucher_file_ids_json JSON NULL COMMENT '财务上传对公回单文件 ID 列表 JSON',
    status VARCHAR(16) NOT NULL DEFAULT 'PENDING' COMMENT '状态：PENDING=待支付/待复核，CONFIRMED=已确认入账，FAILED=失败',
    operator_user_id BIGINT NULL COMMENT '登记/复核财务账号 ID',
    biz_occurred_at DATETIME(3) NOT NULL COMMENT '业务实际发生时间（如银行回单实际到账/交易时间，用于月结关账与跨月对账，区别于录入时间）',
    confirmed_at DATETIME(3) NULL COMMENT '财务确认入账时间',
    remark VARCHAR(512) NULL COMMENT '财务备注',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_payment_no (tenant_id, payment_no),
    UNIQUE KEY uk_tenant_idempotency (tenant_id, idempotency_key),
    KEY idx_tenant_order (tenant_id, order_id, pay_type),
    KEY idx_tenant_occurred (tenant_id, biz_occurred_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='收付款、对公核销与原路退定不可变流水表（只追加不可删除）';

-- ----------------------------------------------------------------------------
-- 10. cc-commission（双主体多级分润引擎，4 张）
-- ----------------------------------------------------------------------------

CREATE TABLE com_rule (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    rule_code VARCHAR(64) NOT NULL COMMENT '规则编码',
    version INT NOT NULL DEFAULT 1 COMMENT '规则版本号',
    rule_name VARCHAR(128) NOT NULL COMMENT '规则名称',
    subject_type VARCHAR(16) NOT NULL COMMENT '费用主体：DEALER=渠道成交佣金，PROMOTER=推广方线索费',
    strategy_type VARCHAR(24) NOT NULL COMMENT '策略类型：MULTI_LEVEL=多级比例，LEVEL_DIFF=等级极差，FIXED_LEAD=固定线索费',
    trigger_node VARCHAR(24) NOT NULL DEFAULT 'ORDER_DELIVERED' COMMENT '触发计费节点：LEAD_VALID/ORDER_LOCKED/ORDER_DELIVERED',
    config_json JSON NOT NULL COMMENT '比例/极差/固定金额详细配置 JSON（万分比或分）',
    effective_from DATETIME(3) NOT NULL COMMENT '生效开始时间',
    effective_to DATETIME(3) NULL COMMENT '生效截止时间（NULL 表示长期有效）',
    status VARCHAR(16) NOT NULL DEFAULT 'ACTIVE' COMMENT '状态：DRAFT/ACTIVE/INACTIVE',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_rule_ver (tenant_id, rule_code, version, delete_token),
    KEY idx_tenant_active (tenant_id, subject_type, status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='双主体分润与线索费规则主表';

CREATE TABLE com_rule_override (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    rule_id BIGINT NOT NULL COMMENT '所属主规则 ID',
    target_type VARCHAR(16) NOT NULL COMMENT '覆盖对象：CATEGORY/SKU（含组合 SKU）',
    target_id VARCHAR(64) NOT NULL COMMENT '目标编码或 ID',
    override_config_json JSON NOT NULL COMMENT '覆盖比例或固定金额配置 JSON',
    deleted_at DATETIME(3) NULL COMMENT '软删除时间',
    delete_token BIGINT NOT NULL DEFAULT 0 COMMENT '软删除令牌',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_rule_target (tenant_id, rule_id, target_type, target_id, delete_token)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='按类目/SKU/方案分润覆盖规则表';

CREATE TABLE com_record (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    record_no VARCHAR(64) NOT NULL COMMENT '分润明细单号',
    order_id BIGINT NULL COMMENT '关联订单 ID（线索费模式可为空）',
    order_item_id BIGINT NULL COMMENT '关联订单行 ID',
    lead_id BIGINT NULL COMMENT '关联线索 ID（推广方线索费模式填写）',
    subject_type VARCHAR(16) NOT NULL COMMENT '费用主体：DEALER/PROMOTER',
    beneficiary_partner_id BIGINT NOT NULL COMMENT '受益伙伴/推广方 ID',
    commission_level TINYINT NOT NULL DEFAULT 1 COMMENT '分佣层级（1=直推/成交方，2=上级）',
    rule_id BIGINT NOT NULL COMMENT '命中规则 ID',
    rule_version INT NOT NULL COMMENT '命中规则版本',
    base_amount_cents BIGINT NOT NULL DEFAULT 0 COMMENT '计佣基数金额（分）',
    rate_bps INT NOT NULL DEFAULT 0 COMMENT '适用万分比（固定额模式为 0）',
    commission_cents BIGINT NOT NULL COMMENT '应得分润/线索费金额（分）',
    reversed_cents BIGINT NOT NULL DEFAULT 0 COMMENT '累计已冲正金额（分）',
    status VARCHAR(16) NOT NULL DEFAULT 'PENDING' COMMENT '状态：PENDING=预计待生效，FROZEN=已入冻结，SETTLED=已结算解冻，REVERSED=已全额冲正',
    settled_at DATETIME(3) NULL COMMENT '结算解冻时间',
    reversed_at DATETIME(3) NULL COMMENT '全额冲正时间',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_record_no (tenant_id, record_no),
    KEY idx_tenant_order (tenant_id, order_id),
    KEY idx_tenant_beneficiary (tenant_id, beneficiary_partner_id, status, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='双主体分润与线索费核算明细表';

CREATE TABLE com_reversal (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    reversal_no VARCHAR(64) NOT NULL COMMENT '冲正单号',
    commission_record_id BIGINT NOT NULL COMMENT '原分润明细 ID',
    reverse_order_id BIGINT NOT NULL COMMENT '关联逆向退单 ID',
    beneficiary_partner_id BIGINT NOT NULL COMMENT '被冲正伙伴 ID',
    reversal_cents BIGINT NOT NULL COMMENT '冲正扣减金额（分，正数表示应扣减额）',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_reversal_no (tenant_id, reversal_no),
    KEY idx_tenant_record (tenant_id, commission_record_id),
    KEY idx_tenant_reverse_order (tenant_id, reverse_order_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='逆向分润冲正单表（只追加不可删除）';

-- ----------------------------------------------------------------------------
-- 11. cc-settlement（四桶结算账户、账本与提现对账，4 张）
-- ----------------------------------------------------------------------------

CREATE TABLE set_account (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    partner_id BIGINT NOT NULL COMMENT '归属渠道商/推广方 ID',
    frozen_cents BIGINT NOT NULL DEFAULT 0 COMMENT '冻结余额（分，非负）',
    available_cents BIGINT NOT NULL DEFAULT 0 COMMENT '可提现余额（分，非负）',
    withdrawing_cents BIGINT NOT NULL DEFAULT 0 COMMENT '提现中冻结余额（分，非负）',
    debt_cents BIGINT NOT NULL DEFAULT 0 COMMENT '待抵扣欠款余额（分，非负，新佣金解冻优先抵扣）',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_partner (tenant_id, partner_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='四桶结算账户表（四非负余额列 + 乐观锁）';

CREATE TABLE set_ledger (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    ledger_no VARCHAR(64) NOT NULL COMMENT '账本流水号',
    account_id BIGINT NOT NULL COMMENT '结算账户 ID',
    partner_id BIGINT NOT NULL COMMENT '伙伴/推广方 ID',
    idempotency_key VARCHAR(128) NOT NULL COMMENT '入账幂等键（防重复记账）',
    biz_type VARCHAR(32) NOT NULL COMMENT '业务类型：COMMISSION_FREEZE/COMMISSION_SETTLE/DEBT_OFFSET/REVERSAL_DEDUCT/WITHDRAW_LOCK/WITHDRAW_SUCCESS/WITHDRAW_FAIL/MANUAL_ADJUST',
    biz_id BIGINT NOT NULL COMMENT '关联业务单 ID',
    bucket_type VARCHAR(16) NOT NULL COMMENT '变动资金桶：FROZEN/AVAILABLE/WITHDRAWING/DEBT',
    delta_cents BIGINT NOT NULL COMMENT '变动金额（分，正为增、负为减）',
    balance_after_cents BIGINT NOT NULL COMMENT '变动后该桶余额（分）',
    remark VARCHAR(512) NULL COMMENT '流水摘要',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '记账时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_ledger_no (tenant_id, ledger_no),
    UNIQUE KEY uk_tenant_idempotency (tenant_id, idempotency_key),
    KEY idx_tenant_partner_created (tenant_id, partner_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='Append-Only 幂等结算资金流水账本表（只追加不可删改）';

CREATE TABLE set_withdrawal (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    withdrawal_no VARCHAR(64) NOT NULL COMMENT '提现单号',
    account_id BIGINT NOT NULL COMMENT '结算账户 ID',
    partner_id BIGINT NOT NULL COMMENT '申请伙伴/推广方 ID',
    apply_cents BIGINT NOT NULL COMMENT '申请提现金额（分）',
    fee_cents BIGINT NOT NULL DEFAULT 0 COMMENT '手续费（分）',
    net_cents BIGINT NOT NULL COMMENT '实际应打款净额（分）',
    receive_account_json JSON NOT NULL COMMENT '收款账户信息 JSON（开户行/户名/账号掩码）',
    approval_instance_id BIGINT NULL COMMENT '提现审批实例 ID',
    status VARCHAR(24) NOT NULL DEFAULT 'PENDING' COMMENT '状态：PENDING=审批中，APPROVED=待打款，PAID=已打款，REJECTED=已驳回，FAILED=打款失败',
    payout_voucher_file_id BIGINT NULL COMMENT '财务打款回单文件 ID',
    paid_at DATETIME(3) NULL COMMENT '打款完成时间',
    terminated_at DATETIME(3) NULL COMMENT '驳回/终止时间',
    version INT NOT NULL DEFAULT 0 COMMENT '乐观锁版本号',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_withdrawal_no (tenant_id, withdrawal_no),
    KEY idx_tenant_partner_status (tenant_id, partner_id, status, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='伙伴提现申请与打款核销表';

CREATE TABLE set_statement (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NOT NULL COMMENT '租户 ID',
    statement_no VARCHAR(64) NOT NULL COMMENT '对账单号',
    partner_id BIGINT NOT NULL COMMENT '伙伴/推广方 ID',
    period_month CHAR(7) NOT NULL COMMENT '账期月份（YYYY-MM）',
    settled_cents BIGINT NOT NULL DEFAULT 0 COMMENT '本期已结算金额（分）',
    reversed_cents BIGINT NOT NULL DEFAULT 0 COMMENT '本期冲正扣减金额（分）',
    withdrawn_cents BIGINT NOT NULL DEFAULT 0 COMMENT '本期已打款金额（分）',
    ending_available_cents BIGINT NOT NULL DEFAULT 0 COMMENT '期末可提现余额（分）',
    ending_debt_cents BIGINT NOT NULL DEFAULT 0 COMMENT '期末待抵扣欠款（分）',
    status VARCHAR(16) NOT NULL DEFAULT 'DRAFT' COMMENT '状态：DRAFT=待确认，CONFIRMED=双方已确认，PAID=已结清',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '创建时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_tenant_partner_month (tenant_id, partner_id, period_month)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='月度结算对账单表';

-- ----------------------------------------------------------------------------
-- 12. cc-integration（开放回调与三方防腐层，1 张）
-- ----------------------------------------------------------------------------

CREATE TABLE int_callback_log (
    id BIGINT NOT NULL COMMENT '主键 ID（雪花算法生成）',
    tenant_id BIGINT NULL COMMENT '租户 ID',
    channel_code VARCHAR(32) NOT NULL COMMENT '外部通道编码（WECHAT_PAY/WECHAT_REFUND/OPEN_API）',
    idempotency_key VARCHAR(128) NOT NULL COMMENT '回调唯一幂等键',
    request_headers_json JSON NULL COMMENT '脱敏后的请求头 JSON',
    payload_json JSON NOT NULL COMMENT '回调原始负载 JSON',
    verify_status VARCHAR(16) NOT NULL COMMENT '验签状态：PASSED/FAILED',
    process_status VARCHAR(16) NOT NULL DEFAULT 'RECEIVED' COMMENT '处理状态：RECEIVED/PROCESSED/FAILED',
    error_message VARCHAR(512) NULL COMMENT '失败原因',
    created_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) COMMENT '接收时间',
    updated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3) COMMENT '更新时间',
    extra_json JSON NULL COMMENT '预留扩展 JSON',
    PRIMARY KEY (id),
    UNIQUE KEY uk_channel_idempotency (channel_code, idempotency_key),
    KEY idx_tenant_created (tenant_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='外部支付与开放回调验签幂等日志表（只追加不可删除）';

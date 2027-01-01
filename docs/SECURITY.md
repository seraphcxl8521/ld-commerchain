# Security（安全、隐私、权限与审计基线）

> 职责：定义 `ld-commerchain` 不可妥协的安全红线；当实现便利与本文件冲突时，本文件优先。

## 1. 五通道物理鉴权隔离
- `/api/platform/**`：`StpLogic("platform")`
- `/api/tenant/**`：`StpLogic("tenant")`
- `/api/partner/**`：`StpLogic("partner")`
- `/api/mall/**`：`StpLogic("customer")`
- `/api/open/v1/**`：HMAC 签名 + 时间戳防重放 + 幂等键校验（结果入 `int_callback_log`）
- 账号改密、禁用或离职时自增 `iam_user.token_version` 实现秒级踢下线。

## 2. 多租户与两层数据权限（Fail-Closed）
- `tenant_id` 仅从已校验 Token 上下文提取，严禁信任前端入参；MyBatis-Plus `TenantLineInnerInterceptor` 自动注入 `tenant_id = ?`。
- 所有租户业务表必须在数据权限注册表登记，未登记表默认拒绝访问。
- 共享大客户（`ownership_mode = 'SHARED_KEY_ACCOUNT'`）与赛马项目（`compete_mode = 'RACING'`）下，渠道端查询 `crm_follow_up` 与 `crm_project_participant` 强制按 `partner_id = current_partner_id` 隔离，防跨渠道商业机密泄露。

## 3. PII 加密存储与敏感读取审计
- 手机号统一三列存储：`mobile_encrypted`（AES-GCM 密文）、`mobile_hash`（带盐 HMAC-SHA256 盲索引）、`mobile_masked`（脱敏展示）。
- 列表查询与 CSV 导出默认仅返回 `mobile_masked`；查看明文必须走独立授权接口并写入 `cmn_audit_log(action='SENSITIVE_READ')`。
- 文档、代码、日志与审计 `detail` 中严禁出现真实密钥、Token、密码、`.env` 值或明文 PII。

## 4. SQL、导出与资金安全红线
- 所有 SQL 100% 参数化，严禁拼接用户输入或使用 `${...}`。
- 受控 CSV 导出强制校验：时间窗上限、行数预检、Redis 频次限流、单元格防公式注入（`=`, `+`, `-`, `@` 前缀转义）、PII 脱敏与审计留痕。
- 支付回调与原路退定金强制使用 `idempotency_key` 唯一约束防重；财务流水与账本写入校验 `biz_occurred_at > plt_tenant_setting.accounting_lock_date`。

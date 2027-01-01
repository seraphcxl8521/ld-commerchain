# Reliability（部署、备份、幂等与可靠性基线）

> 职责：定义 `ld-commerchain` 的运行拓扑、数据一致性保障、定时任务锁与备份恢复策略。

## 1. 部署拓扑演进
- **起步阶段（单机 / 双 ECS Docker Compose）**：
  - Nginx 反向代理 + Spring Boot 模块化单体 + MySQL 8.0（独立云盘卷 + ROW Binlog）+ Redis 7（AOF 持久化）+ MinIO（S3 兼容私有桶）。
  - MySQL / Redis 仅内网监听，零公网暴露；支持单槽 30 秒发布与失败自动回滚。
- **规模化阶段（云托管多租户）**：
  - 所有中间件通过标准协议与环境变量注入，零业务代码改造平滑迁移至云托管 RDS + 云 Redis + 阿里云 OSS / 腾讯云 COS。

## 2. 异步一致性与定时任务可靠性
- **MySQL 本地 Outbox**：跨模块事件与业务写操作同事务落库 `cmn_outbox_event`，由后台调度器按指数退避重试（5 档退避，超限转 `FAILED` 死信告警）；消费端按 `cmn_event_consume_log(tenant_id, consumer_group, event_key)` 强制幂等。
- **ShedLock JDBC**：所有 `@Scheduled` 定时任务（Outbox 派发、公海超时回收与预警、验收 `T+N` 佣金解冻、对账/查单收敛）必须加 `@SchedulerLock`（`shedlock` 表 + `usingDbTime()`），抗多实例并发与 Redis 重启丢锁。
- **状态机并发保护**：核心状态机主表（`apr_instance`、`crm_lead`、`crm_project`、`ord_order`、`ord_reverse_order`、`set_account`、`set_withdrawal`）强制使用乐观锁 `version`，关键建档/抢单叠加 Redisson 分布式锁。
- **外部 HTTP 隔离**：严禁在 `@Transactional` 数据库事务内发起同步外部 HTTP 调用（如微信支付下单/退款）。

## 3. 备份与恢复（上线前落地）
- MySQL 每日全量备份 + 定时 Binlog 增量归档至私有对象存储桶，并定期执行恢复演练。
- 审计日志（`cmn_audit_log`、`plt_audit_log`）与资金账本（`fin_payment_record`、`set_ledger`）只追加不删除。

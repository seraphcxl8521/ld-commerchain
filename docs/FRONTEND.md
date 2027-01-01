# Frontend（双端前端工程约定）

> 职责：记录 `frontend-admin` 与 `frontend-mobile` 的技术栈、目录边界、接口通道与通用交互规范。

## 1. 技术栈（已确认）
- **PC 管理端（`frontend-admin`）**：Vue 3 + TypeScript + Vite + Pinia + Vue Router + Element Plus + Axios + pnpm。
- **移动端 / 小程序（`frontend-mobile`）**：`uni-app CLI`（Vue 3 + TypeScript + Vite + Pinia）+ `Wot Design Uni`（一套代码编译微信小程序 + H5 兜底页）。

## 2. 接口通道隔离
- `frontend-admin` 维护双 Axios 实例物理隔离：
  - `platformHttp` → `/api/platform/**`（Sa-Token `platform` 通道）
  - `tenantHttp` → `/api/tenant/**`（Sa-Token `tenant` 通道）
- `frontend-mobile` 按登录身份路由对应通道：
  - 终端客户 → `/api/mall/**`
  - 渠道伙伴 / 推广方 → `/api/partner/**`
  - 内部管理视角 → `/api/tenant/**`
- 严禁前端在请求体或 URL 参数中伪造或透传 `tenant_id` 作为鉴权依据；`tenant_id` 全部由服务端 Token 上下文提取。

## 3. 单据查询与受控导出约定
- 所有列表单据统一使用服务端分页与白名单查询参数：`timeField`、`from`、`to`、`sortBy`、`sortDir`、`page`、`pageSize`。
- 受控 CSV 导出走后端流式接口（UTF-8 BOM），前端仅触发下载并展示限流/行数超限提示，不在前端全量拉表拼 CSV。

## 4. 质量门禁（工程初始化后启用）
- `make verify-frontend`：`vue-tsc --noEmit` 类型检查 + `vite build` + Vitest 单测（双端覆盖 Admin + Mobile H5 + 微信小程序构建）。

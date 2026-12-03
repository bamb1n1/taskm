// =============================================================================
// Перечисления (1-в-1 с backend/app/db/models.py)
// =============================================================================
export type RoleCode = 'admin' | 'manager' | 'user';

export type PermissionCode =
  | 'task:create'
  | 'task:edit'
  | 'task:close'
  | 'task:reopen'
  | 'task:delete'
  | 'kanban:manage_columns'
  | 'recurring:manage';

export type TaskPriority = 'low' | 'medium' | 'high' | 'critical';

export type SystemStatusCode =
  | 'new'
  | 'in_progress'
  | 'in_review'
  | 'closed'
  | 'failed';

// =============================================================================
// Роли, права (RBAC) и пользователи
// =============================================================================
export interface Role {
  id: number;
  code: RoleCode;
  name: string;
  description: string | null;
}

export interface Permission {
  id: number;
  code: PermissionCode;
  name: string;
  description: string | null;
}

export interface RolePermissionItem {
  permission_code: PermissionCode;
  permission_name: string;
  description: string | null;
  is_granted: boolean;
}

export interface RolePermissionsMatrix {
  role: Role;
  permissions: RolePermissionItem[];
}

export interface UserPermissionDetail {
  permission_code: PermissionCode;
  permission_name: string;
  description: string | null;
  role_granted: boolean;
  override_granted: boolean | null;
  effective_granted: boolean;
  source: 'admin' | 'override' | 'role';
}

export interface UserPermissions {
  user_id: number;
  username: string;
  full_name: string;
  role: Role;
  permissions: UserPermissionDetail[];
}

export interface UserShort {
  id: number;
  username: string;
  full_name: string;
  is_active: boolean;
  role_code?: RoleCode;
  role_name?: string;
  is_duty_eligible?: boolean;
}

export interface User {
  id: number;
  username: string;
  full_name: string;
  role: Role;
  is_active: boolean;
  is_duty_eligible: boolean;
  must_change_password: boolean;
  password_changed_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface CurrentUser extends User {
  effective_permissions: PermissionCode[];
  is_current_duty: boolean;
}

export interface LoginRequest {
  username: string;
  password: string;
}

export interface AuthTokenResponse {
  access_token: string;
  token_type: 'bearer';
  expires_in: number;
  user: CurrentUser;
}

export interface ChangeOwnPasswordRequest {
  current_password: string;
  new_password: string;
}

export interface AdminCreateUserRequest {
  username: string;
  full_name: string;
  password: string;
  role_code: RoleCode;
  is_duty_eligible?: boolean;
  must_change_password?: boolean;
}

export interface AdminUpdateUserRequest {
  full_name?: string;
  role_code?: RoleCode;
  is_active?: boolean;
  is_duty_eligible?: boolean;
}

export interface AdminResetPasswordRequest {
  new_password: string;
  must_change_password?: boolean;
}

export interface UserDeleteResult {
  user_id: number;
  action: 'deleted' | 'deactivated';
  message: string;
}

// =============================================================================
// Типы задач, теги и колонки канбана (с WIP-лимитом)
// =============================================================================
export interface TaskType {
  id: number;
  name: string;
  color_hex: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface TaskTypeCreateRequest {
  name: string;
  color_hex: string;
  is_active?: boolean;
}

export interface TaskTypeUpdateRequest {
  name?: string;
  color_hex?: string;
  is_active?: boolean;
}

export interface Tag {
  id: number;
  name: string;
  color_hex: string;
}

export interface TagCreateRequest {
  name: string;
  color_hex?: string;
}

export interface TagUpdateRequest {
  name?: string;
  color_hex?: string;
}

export interface Column {
  id: number;
  code: SystemStatusCode | string | null;
  name: string;
  color_hex: string | null;
  position: number;
  wip_limit: number | null;
  is_closed: boolean;
  requires_completed_checklist: boolean;
  is_system: boolean;
}

export interface ColumnCreateRequest {
  name: string;
  color_hex?: string | null;
  position?: number;
  wip_limit?: number | null;
  is_closed?: boolean;
  requires_completed_checklist?: boolean;
}

export interface ColumnUpdateRequest {
  name?: string;
  color_hex?: string | null;
  position?: number;
  wip_limit?: number | null;
  clear_wip_limit?: boolean;
  is_closed?: boolean;
  requires_completed_checklist?: boolean;
}

// =============================================================================
// Подзадачи (чек-лист), вложения, комментарии и задачи
// =============================================================================
export interface Subtask {
  id: number;
  task_id: number;
  title: string;
  is_completed: boolean;
  position: number;
  completed_by: UserShort | null;
  completed_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface SubtaskCreateRequest {
  title: string;
  position?: number;
}

export interface SubtaskUpdateRequest {
  title?: string;
  is_completed?: boolean;
  position?: number;
}

export interface Attachment {
  id: number;
  task_id: number;
  uploaded_by: UserShort;
  original_filename: string;
  mime_type: string;
  file_size_bytes: number;
  sha256_hash: string | null;
  created_at: string;
}

export interface Comment {
  id: number;
  task_id: number;
  author: UserShort;
  body: string;
  is_edited: boolean;
  created_at: string;
  updated_at: string;
}

/**
 * Компактная карточка задачи (Канбан-доска и списки).
 * Бизнес-правило: дата начала задачи всегда равна created_at.
 */
export interface Task {
  id: number;
  title: string;
  priority: TaskPriority;
  deadline: string; // YYYY-MM-DD
  board_order: number;
  author: UserShort;
  assignee: UserShort | null;
  is_duty_task: boolean;
  recurring_rule_id: number | null;
  task_type: TaskType;
  status: Column;
  tags: Tag[];
  checklist_total: number;
  checklist_completed: number;
  attachments_count: number;
  comments_count: number;
  closed_at: string | null;
  created_at: string; // Дата начала задачи = дата создания (ISO UTC)
  updated_at: string;
}

/** Полная карточка задачи для модального окна редактирования */
export interface TaskDetail extends Task {
  description: string; // Markdown
  closed_by: UserShort | null;
  checklist_items: Subtask[];
  attachments: Attachment[];
  comments: Comment[];
}

export interface TaskListResponse {
  total: number;
  limit: number;
  offset: number;
  items: Task[];
}

export interface TaskFilterParams {
  q?: string;
  assignee_id?: number;
  author_id?: number;
  task_type_id?: number;
  status_id?: number;
  priority?: TaskPriority;
  tag_ids?: number[];
  is_closed?: boolean;
  include_old_closed?: boolean;
  deadline_from?: string;
  deadline_to?: string;
  limit?: number;
  offset?: number;
}

export interface TaskCreateRequest {
  title: string;
  description: string;
  author_id?: number;
  assignee_id?: number;
  is_duty_task?: boolean;
  priority?: TaskPriority;
  task_type_id: number;
  status_id?: number;
  deadline: string; // YYYY-MM-DD
  tag_ids?: number[];
  checklist_items?: string[];
}

export interface TaskUpdateRequest {
  title?: string;
  description?: string;
  author_id?: number;
  assignee_id?: number;
  is_duty_task?: boolean;
  priority?: TaskPriority;
  task_type_id?: number;
  status_id?: number;
  deadline?: string;
  tag_ids?: number[];
}

export interface KanbanBoardColumn extends Column {
  tasks_count: number;
  wip_exceeded: boolean;
  tasks: Task[];
}

export interface KanbanBoard {
  columns: KanbanBoardColumn[];
  total_tasks: number;
}

export interface MoveTaskRequest {
  target_status_id: number;
  target_position: number;
}

// =============================================================================
// Календарь и аналитика
// =============================================================================
export interface CalendarTask {
  id: number;
  title: string;
  deadline: string; // YYYY-MM-DD
  priority: TaskPriority;
  task_type: TaskType;
  status: Column;
  assignee: UserShort | null;
  is_duty_task: boolean;
  recurring_rule_id: number | null;
  tags: Tag[];
  is_overdue: boolean;
}

export interface CalendarFilterParams {
  date_from: string; // YYYY-MM-DD
  date_to: string; // YYYY-MM-DD
  assignee_id?: number;
  task_type_id?: number;
  priority?: TaskPriority;
  tag_ids?: number[];
  include_closed?: boolean;
}

export interface AnalyticsRow {
  user_id: number;
  username: string;
  full_name: string;
  role_name: string;
  is_active: boolean;
  completed_count: number;
  failed_count: number;
  total_finalized: number;
  in_progress_count: number;
  completed_percent: number;
  failed_percent: number;
}

export interface TeamAnalyticsSummary {
  total_completed: number;
  total_failed: number;
  total_finalized: number;
  total_in_progress: number;
  completed_percent: number;
  failed_percent: number;
}

export interface EmployeeAnalyticsResponse {
  date_from: string | null;
  date_to: string | null;
  summary: TeamAnalyticsSummary;
  employees: AnalyticsRow[];
}

export interface AnalyticsFilterParams {
  date_from?: string;
  date_to?: string;
  include_inactive?: boolean;
}

/**
 * Единая утилита бизнес-правила:
 * дата начала любой задачи всегда равна дате ее создания (created_at).
 */
export function getTaskStartDate(task: Pick<Task, 'created_at'>): Date {
  return new Date(task.created_at);
}

// =============================================================================
// Модуль «Дежурства»
// =============================================================================
export type DutyHandoverType = 'regular' | 'emergency' | 'initial_assign';
export type DutyHandoverStatus = 'submitted' | 'accepted' | 'approved' | 'cancelled';

export interface DutyTemplateChecklistItem {
  key: string;
  title: string;
}

export interface DutyTemplateFieldItem {
  key: string;
  label: string;
  default_value: string;
}

export interface DutyTemplate {
  id: number;
  name: string;
  checklist_schema: DutyTemplateChecklistItem[];
  fields_schema: DutyTemplateFieldItem[];
  updated_by: UserShort | null;
  created_at: string;
  updated_at: string;
}

export interface DutyTemplateUpdateRequest {
  name: string;
  checklist_schema: DutyTemplateChecklistItem[];
  fields_schema: DutyTemplateFieldItem[];
}

export interface DutySnapshotChecklistAnswer {
  key: string;
  title: string;
  is_checked: boolean;
  note: string;
}

export interface DutySnapshotFieldAnswer {
  key: string;
  label: string;
  value: string;
}

export interface DutyHandoverSnapshot {
  template_name: string;
  checklist: DutySnapshotChecklistAnswer[];
  fields: DutySnapshotFieldAnswer[];
}

export interface DutyHandoverSubmitRequest {
  checklist: Array<{ key: string; is_checked: boolean; note: string }>;
  fields: Array<{ key: string; value: string }>;
}

export interface DutyHandoverListItem {
  id: number;
  handover_type: DutyHandoverType;
  status: DutyHandoverStatus;
  shift_started_at: string;
  shift_ended_at: string | null;
  from_user: UserShort | null;
  to_user: UserShort | null;
  approved_by: UserShort | null;
  approved_at: string | null;
  submitted_at: string | null;
  accepted_at: string | null;
  receiver_notes: string | null;
  emergency_reason: string | null;
  created_at: string;
  updated_at: string;
}

export interface DutyHandoverDetail extends DutyHandoverListItem {
  snapshot_payload: DutyHandoverSnapshot;
}

export interface DutyHandoverListResponse {
  total: number;
  limit: number;
  offset: number;
  items: DutyHandoverListItem[];
}

export interface DutyState {
  current_user: UserShort | null;
  shift_started_at: string | null;
  pending_handover: DutyHandoverListItem | null;
  eligible_users: UserShort[];
}

export interface DutyCalendarEntry {
  id: number | null;
  user: UserShort;
  shift_started_at: string;
  shift_ended_at: string | null;
  status: 'active' | 'submitted' | 'accepted' | 'approved';
  handover_type: 'active' | 'regular' | 'emergency';
}

// =============================================================================
// Повторяющиеся задачи (Recurring Tasks)
// =============================================================================
export type RecurringScheduleType = 'daily' | 'weekly' | 'monthly' | 'interval_days';

export interface RecurringTaskRule {
  id: number;
  title: string;
  description: string;
  task_type: TaskType;
  priority: TaskPriority;
  assignee: UserShort | null;
  assign_to_current_duty: boolean;
  column: Column | null;
  tags: number[];
  checklist_template: string[];
  schedule_type: RecurringScheduleType;
  interval_value: number;
  days_of_week: number[] | null;
  day_of_month: number | null;
  deadline_offset_days: number;
  is_active: boolean;
  next_run_at: string | null;
  last_run_at: string | null;
  created_by: UserShort;
  created_at: string;
  updated_at: string;
}

export interface RecurringTaskRuleCreateRequest {
  title: string;
  description: string;
  task_type_id: number;
  priority: TaskPriority;
  assignee_id?: number | null;
  assign_to_current_duty?: boolean;
  column_id?: number | null;
  tags?: number[];
  checklist_template?: string[];
  schedule_type: RecurringScheduleType;
  interval_value?: number;
  days_of_week?: number[] | null;
  day_of_month?: number | null;
  deadline_offset_days: number;
  is_active?: boolean;
}

export type RecurringTaskRuleUpdateRequest = Partial<RecurringTaskRuleCreateRequest>;

// =============================================================================
// База знаний (Wiki) и Контакты
// =============================================================================
export type KbEditPolicy = 'all' | 'privileged' | 'specific';

export interface KbTreeItem {
  id: number;
  parent_id: number | null;
  title: string;
  color_hex: string | null;
  position: number;
  edit_policy: KbEditPolicy;
  children_count: number;
}

export interface KbSearchResult {
  id: number;
  parent_id: number | null;
  title: string;
  snippet: string;
  updated_at: string;
}

export interface KbRevision {
  id: number;
  edited_by: UserShort;
  edited_at: string;
}

export interface KbPageDetail {
  id: number;
  parent_id: number | null;
  title: string;
  color_hex: string | null;
  content: string;
  position: number;
  edit_policy: KbEditPolicy;
  allowed_editors: UserShort[];
  can_edit: boolean;
  can_delete: boolean;
  children_count: number;
  created_by: UserShort;
  updated_by: UserShort;
  created_at: string;
  updated_at: string;
}

export interface Contact {
  id: number;
  full_name: string;
  phones: string[];
  organization: string | null;
  department: string | null;
  created_at: string;
  updated_at: string;
}

export interface ContactCreateRequest {
  full_name: string;
  phones: string[];
  organization?: string | null;
  department?: string | null;
}

export type ContactUpdateRequest = Partial<ContactCreateRequest>;

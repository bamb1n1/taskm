import { apiClient, tokenStorage } from './client';
import type {
  AdminCreateUserRequest,
  AdminResetPasswordRequest,
  AdminUpdateUserRequest,
  AnalyticsFilterParams,
  Attachment,
  AuthTokenResponse,
  CalendarFilterParams,
  CalendarTask,
  ChangeOwnPasswordRequest,
  Column,
  ColumnCreateRequest,
  ColumnUpdateRequest,
  Comment,
  Contact,
  ContactCreateRequest,
  ContactUpdateRequest,
  CurrentUser,
  DutyCalendarEntry,
  DutyHandoverDetail,
  DutyHandoverListResponse,
  DutyHandoverStatus,
  DutyHandoverSubmitRequest,
  DutyState,
  DutyTemplate,
  DutyTemplateUpdateRequest,
  EmployeeAnalyticsResponse,
  KanbanBoard,
  KbEditPolicy,
  KbPageDetail,
  KbRevision,
  KbSearchResult,
  KbTreeItem,
  LoginRequest,
  MoveTaskRequest,
  PermissionCode,
  RecurringTaskRule,
  RecurringTaskRuleCreateRequest,
  RecurringTaskRuleUpdateRequest,
  RoleCode,
  RolePermissionsMatrix,
  Subtask,
  SubtaskCreateRequest,
  SubtaskUpdateRequest,
  Tag,
  TagCreateRequest,
  TagUpdateRequest,
  TaskCreateRequest,
  TaskDetail,
  TaskFilterParams,
  TaskListResponse,
  TaskType,
  TaskTypeCreateRequest,
  TaskTypeUpdateRequest,
  TaskUpdateRequest,
  User,
  UserDeleteResult,
  UserPermissions,
  UserShort,
} from '../types';

// =============================================================================
// 1. Аутентификация
// =============================================================================
export const authApi = {
  async login(payload: LoginRequest): Promise<AuthTokenResponse> {
    const { data } = await apiClient.post<AuthTokenResponse>('/auth/login', payload);
    tokenStorage.set(data.access_token);
    return data;
  },
  async logout(): Promise<void> {
    try {
      await apiClient.post('/auth/logout');
    } finally {
      tokenStorage.clear();
    }
  },
  async me(): Promise<CurrentUser> {
    const { data } = await apiClient.get<CurrentUser>('/auth/me');
    return data;
  },
  async changePassword(payload: ChangeOwnPasswordRequest): Promise<AuthTokenResponse> {
    const { data } = await apiClient.post<AuthTokenResponse>('/auth/change-password', payload);
    tokenStorage.set(data.access_token);
    return data;
  },
};

// =============================================================================
// 2. Пользователи и RBAC
// =============================================================================
export const usersApi = {
  async getDirectory(): Promise<UserShort[]> {
    const { data } = await apiClient.get<UserShort[]>('/users/directory');
    return data;
  },
  async list(params?: {
    include_inactive?: boolean;
    role_code?: RoleCode;
    q?: string;
  }): Promise<User[]> {
    const { data } = await apiClient.get<User[]>('/users', { params });
    return data;
  },
  async create(payload: AdminCreateUserRequest): Promise<User> {
    const { data } = await apiClient.post<User>('/users', payload);
    return data;
  },
  async update(userId: number, payload: AdminUpdateUserRequest): Promise<User> {
    const { data } = await apiClient.patch<User>(`/users/${userId}`, payload);
    return data;
  },
  async delete(userId: number): Promise<UserDeleteResult> {
    const { data } = await apiClient.delete<UserDeleteResult>(`/users/${userId}`);
    return data;
  },
  async resetPassword(userId: number, payload: AdminResetPasswordRequest): Promise<User> {
    const { data } = await apiClient.post<User>(`/users/${userId}/reset-password`, payload);
    return data;
  },
};

export const rbacApi = {
  async getMatrix(): Promise<RolePermissionsMatrix[]> {
    const { data } = await apiClient.get<RolePermissionsMatrix[]>('/rbac/matrix');
    return data;
  },
  async updateRolePermissions(
    roleCode: RoleCode,
    permissions: Partial<Record<PermissionCode, boolean>>
  ): Promise<RolePermissionsMatrix> {
    const { data } = await apiClient.put<RolePermissionsMatrix>(
      `/rbac/roles/${roleCode}/permissions`,
      { permissions }
    );
    return data;
  },
  async getUserPermissions(userId: number): Promise<UserPermissions> {
    const { data } = await apiClient.get<UserPermissions>(`/rbac/users/${userId}/permissions`);
    return data;
  },
  async updateUserOverrides(
    userId: number,
    overrides: Partial<Record<PermissionCode, boolean | null>>
  ): Promise<UserPermissions> {
    const { data } = await apiClient.put<UserPermissions>(
      `/rbac/users/${userId}/permissions`,
      { overrides }
    );
    return data;
  },
};

// =============================================================================
// 3. Типы задач и теги
// =============================================================================
export const taskTypesApi = {
  async list(onlyActive = false): Promise<TaskType[]> {
    const { data } = await apiClient.get<TaskType[]>('/task-types', {
      params: { only_active: onlyActive },
    });
    return data;
  },
  async create(payload: TaskTypeCreateRequest): Promise<TaskType> {
    const { data } = await apiClient.post<TaskType>('/task-types', payload);
    return data;
  },
  async update(taskTypeId: number, payload: TaskTypeUpdateRequest): Promise<TaskType> {
    const { data } = await apiClient.patch<TaskType>(`/task-types/${taskTypeId}`, payload);
    return data;
  },
  async delete(taskTypeId: number): Promise<void> {
    await apiClient.delete(`/task-types/${taskTypeId}`);
  },
};

export const tagsApi = {
  async list(): Promise<Tag[]> {
    const { data } = await apiClient.get<Tag[]>('/tags');
    return data;
  },
  async create(payload: TagCreateRequest): Promise<Tag> {
    const { data } = await apiClient.post<Tag>('/tags', payload);
    return data;
  },
  async update(tagId: number, payload: TagUpdateRequest): Promise<Tag> {
    const { data } = await apiClient.patch<Tag>(`/tags/${tagId}`, payload);
    return data;
  },
  async delete(tagId: number): Promise<void> {
    await apiClient.delete(`/tags/${tagId}`);
  },
};

// =============================================================================
// 4. Канбан-доска и колонки
// =============================================================================
export const kanbanApi = {
  async getBoard(
    params?: Pick<TaskFilterParams, 'q' | 'assignee_id' | 'task_type_id' | 'priority' | 'tag_ids'> & {
      only_overdue?: boolean;
      only_duty?: boolean;
      status_slug?: string;
    }
  ): Promise<KanbanBoard> {
    const { data } = await apiClient.get<KanbanBoard>('/kanban/board', { params });
    return data;
  },
  async moveTask(taskId: number, payload: MoveTaskRequest): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>(`/kanban/tasks/${taskId}/move`, payload);
    return data;
  },
  async listColumns(): Promise<Column[]> {
    const { data } = await apiClient.get<Column[]>('/kanban/columns');
    return data;
  },
  async createColumn(payload: ColumnCreateRequest): Promise<Column> {
    const { data } = await apiClient.post<Column>('/kanban/columns', payload);
    return data;
  },
  async updateColumn(columnId: number, payload: ColumnUpdateRequest): Promise<Column> {
    const { data } = await apiClient.patch<Column>(`/kanban/columns/${columnId}`, payload);
    return data;
  },
  async reorderColumns(columnIds: number[]): Promise<Column[]> {
    const { data } = await apiClient.put<Column[]>('/kanban/columns/reorder', {
      column_ids: columnIds,
    });
    return data;
  },
  async deleteColumn(columnId: number): Promise<void> {
    await apiClient.delete(`/kanban/columns/${columnId}`);
  },
};

// =============================================================================
// 5. Задачи, чек-листы, вложения и комментарии
// =============================================================================
export const tasksApi = {
  async list(params?: TaskFilterParams): Promise<TaskListResponse> {
    const { data } = await apiClient.get<TaskListResponse>('/tasks', { params });
    return data;
  },
  async getById(taskId: number): Promise<TaskDetail> {
    const { data } = await apiClient.get<TaskDetail>(`/tasks/${taskId}`);
    return data;
  },
  async create(payload: TaskCreateRequest): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>('/tasks', payload);
    return data;
  },
  async update(taskId: number, payload: TaskUpdateRequest): Promise<TaskDetail> {
    const { data } = await apiClient.patch<TaskDetail>(`/tasks/${taskId}`, payload);
    return data;
  },
  async delete(taskId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}`);
  },
  async returnFromReview(taskId: number, reason: string): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>(`/tasks/${taskId}/return-from-review`, {
      reason,
    });
    return data;
  },
  async exportCsv(params?: Record<string, unknown>): Promise<void> {
    const response = await apiClient.get<Blob>('/tasks/export', { params, responseType: 'blob' });
    triggerBlobDownload(response.data, 'tasks_export.csv');
  },

  // Подзадачи / чек-листы
  async addSubtask(taskId: number, payload: SubtaskCreateRequest): Promise<Subtask> {
    const { data } = await apiClient.post<Subtask>(`/tasks/${taskId}/checklist`, payload);
    return data;
  },
  async updateSubtask(
    taskId: number,
    itemId: number,
    payload: SubtaskUpdateRequest
  ): Promise<Subtask> {
    const { data } = await apiClient.patch<Subtask>(
      `/tasks/${taskId}/checklist/${itemId}`,
      payload
    );
    return data;
  },
  async deleteSubtask(taskId: number, itemId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}/checklist/${itemId}`);
  },

  // Вложения
  async uploadAttachment(taskId: number, file: File): Promise<Attachment> {
    const formData = new FormData();
    formData.append('file', file);
    const { data } = await apiClient.post<Attachment>(
      `/tasks/${taskId}/attachments`,
      formData,
      { headers: { 'Content-Type': 'multipart/form-data' } }
    );
    return data;
  },
  async downloadAttachment(
    taskId: number,
    attachmentId: number,
    originalFilename: string
  ): Promise<void> {
    const response = await apiClient.get(
      `/tasks/${taskId}/attachments/${attachmentId}/download`,
      { responseType: 'blob' }
    );
    const blobUrl = window.URL.createObjectURL(response.data);
    const link = document.createElement('a');
    link.href = blobUrl;
    link.download = originalFilename;
    document.body.appendChild(link);
    link.click();
    link.remove();
    window.URL.revokeObjectURL(blobUrl);
  },
  async deleteAttachment(taskId: number, attachmentId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}/attachments/${attachmentId}`);
  },

  // Комментарии
  async addComment(taskId: number, body: string): Promise<Comment> {
    const { data } = await apiClient.post<Comment>(`/tasks/${taskId}/comments`, { body });
    return data;
  },
  async updateComment(taskId: number, commentId: number, body: string): Promise<Comment> {
    const { data } = await apiClient.patch<Comment>(
      `/tasks/${taskId}/comments/${commentId}`,
      { body }
    );
    return data;
  },
  async deleteComment(taskId: number, commentId: number): Promise<void> {
    await apiClient.delete(`/tasks/${taskId}/comments/${commentId}`);
  },
};

// =============================================================================
// 6. Календарь и Аналитика
// =============================================================================
export const calendarApi = {
  async getTasks(params: CalendarFilterParams): Promise<CalendarTask[]> {
    const { data } = await apiClient.get<CalendarTask[]>('/calendar/tasks', { params });
    return data;
  },
  async quickUpdateDeadline(taskId: number, deadline: string): Promise<CalendarTask> {
    const { data } = await apiClient.patch<CalendarTask>(
      `/calendar/tasks/${taskId}/deadline`,
      { deadline }
    );
    return data;
  },
};

function triggerBlobDownload(blob: Blob, filename: string): void {
  const url = window.URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  document.body.appendChild(link);
  link.click();
  link.remove();
  window.URL.revokeObjectURL(url);
}

export const analyticsApi = {
  async getEmployeesStats(params?: AnalyticsFilterParams): Promise<EmployeeAnalyticsResponse> {
    const { data } = await apiClient.get<EmployeeAnalyticsResponse>(
      '/analytics/employees',
      { params }
    );
    return data;
  },
  async exportEmployeesCsv(params?: AnalyticsFilterParams): Promise<void> {
    const response = await apiClient.get<Blob>('/analytics/employees/export', {
      params,
      responseType: 'blob',
    });
    triggerBlobDownload(response.data, 'analytics_employees.csv');
  },
};

export interface AppModulesFlags {
  duty_module_enabled: boolean;
  kb_module_enabled: boolean;
  contacts_module_enabled: boolean;
}

export const settingsApi = {
  async getBranding(): Promise<{ app_title: string } & AppModulesFlags> {
    const { data } = await apiClient.get<{ app_title: string } & AppModulesFlags>('/settings/branding');
    return data;
  },
  async updateBranding(appTitle: string): Promise<{ app_title: string } & AppModulesFlags> {
    const { data } = await apiClient.put<{ app_title: string } & AppModulesFlags>('/settings/branding', { app_title: appTitle });
    return data;
  },
  async getMaintenanceFlags(): Promise<{ allow_db_reset: boolean }> {
    const { data } = await apiClient.get<{ allow_db_reset: boolean }>('/settings/maintenance');
    return data;
  },
  async updateModules(payload: Partial<AppModulesFlags>): Promise<AppModulesFlags> {
    const { data } = await apiClient.put<AppModulesFlags>('/settings/modules', payload);
    return data;
  },
  async resetDatabase(
    confirmText: string,
    currentPassword: string
  ): Promise<{ message: string; deleted: Record<string, number> }> {
    const { data } = await apiClient.post<{ message: string; deleted: Record<string, number> }>(
      '/settings/reset-database',
      { confirm_text: confirmText, current_password: currentPassword }
    );
    return data;
  },
};

// =============================================================================
// 7. Модуль «Дежурства»
// =============================================================================
export const dutyApi = {
  async getState(): Promise<DutyState> {
    const { data } = await apiClient.get<DutyState>('/duty/state');
    return data;
  },
  async assignInitial(userId: number): Promise<DutyState> {
    const { data } = await apiClient.post<DutyState>('/duty/assign-initial', {
      user_id: userId,
    });
    return data;
  },
  async emergencySwitch(toUserId: number, reason: string): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.post<DutyHandoverDetail>('/duty/emergency-switch', {
      to_user_id: toUserId,
      reason,
    });
    return data;
  },
  async getTemplate(): Promise<DutyTemplate> {
    const { data } = await apiClient.get<DutyTemplate>('/duty/template');
    return data;
  },
  async updateTemplate(payload: DutyTemplateUpdateRequest): Promise<DutyTemplate> {
    const { data } = await apiClient.put<DutyTemplate>('/duty/template', payload);
    return data;
  },
  async listHandovers(params?: {
    status?: DutyHandoverStatus;
    from_user_id?: number;
    to_user_id?: number;
    date_from?: string;
    date_to?: string;
    limit?: number;
    offset?: number;
  }): Promise<DutyHandoverListResponse> {
    const { data } = await apiClient.get<DutyHandoverListResponse>('/duty/handovers', { params });
    return data;
  },
  async submitHandover(payload: DutyHandoverSubmitRequest): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.post<DutyHandoverDetail>('/duty/handovers', payload);
    return data;
  },
  async getHandover(handoverId: number): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.get<DutyHandoverDetail>(`/duty/handovers/${handoverId}`);
    return data;
  },
  async updateHandover(
    handoverId: number,
    payload: DutyHandoverSubmitRequest
  ): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.patch<DutyHandoverDetail>(
      `/duty/handovers/${handoverId}`,
      payload
    );
    return data;
  },
  async cancelHandover(handoverId: number): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.post<DutyHandoverDetail>(
      `/duty/handovers/${handoverId}/cancel`
    );
    return data;
  },
  async acceptHandover(handoverId: number, receiverNotes: string): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.post<DutyHandoverDetail>(
      `/duty/handovers/${handoverId}/accept`,
      { receiver_notes: receiverNotes }
    );
    return data;
  },
  async approveHandover(handoverId: number): Promise<DutyHandoverDetail> {
    const { data } = await apiClient.post<DutyHandoverDetail>(
      `/duty/handovers/${handoverId}/approve`
    );
    return data;
  },
  async getCalendar(dateFrom: string, dateTo: string): Promise<DutyCalendarEntry[]> {
    const { data } = await apiClient.get<DutyCalendarEntry[]>('/duty/calendar', {
      params: { date_from: dateFrom, date_to: dateTo },
    });
    return data;
  },
  async exportHandoversCsv(params?: Record<string, unknown>): Promise<void> {
    const response = await apiClient.get<Blob>('/duty/handovers/export', {
      params,
      responseType: 'blob',
    });
    triggerBlobDownload(response.data, 'duty_handovers.csv');
  },
};

// =============================================================================
// 8. Повторяющиеся задачи (Recurring Tasks)
// =============================================================================
export const recurringApi = {
  async list(): Promise<RecurringTaskRule[]> {
    const { data } = await apiClient.get<RecurringTaskRule[]>('/recurring');
    return data;
  },
  async create(payload: RecurringTaskRuleCreateRequest): Promise<RecurringTaskRule> {
    const { data } = await apiClient.post<RecurringTaskRule>('/recurring', payload);
    return data;
  },
  async update(
    ruleId: number,
    payload: RecurringTaskRuleUpdateRequest
  ): Promise<RecurringTaskRule> {
    const { data } = await apiClient.patch<RecurringTaskRule>(`/recurring/${ruleId}`, payload);
    return data;
  },
  async delete(ruleId: number): Promise<void> {
    await apiClient.delete(`/recurring/${ruleId}`);
  },
  async runNow(ruleId: number): Promise<TaskDetail> {
    const { data } = await apiClient.post<TaskDetail>(`/recurring/${ruleId}/run-now`);
    return data;
  },
};

// =============================================================================
// 9. База знаний (Wiki) и Контакты
// =============================================================================
export const kbApi = {
  async getTree(): Promise<KbTreeItem[]> {
    const { data } = await apiClient.get<KbTreeItem[]>('/kb/tree');
    return data;
  },
  async search(q: string): Promise<KbSearchResult[]> {
    const { data } = await apiClient.get<KbSearchResult[]>('/kb/search', { params: { q } });
    return data;
  },
  async getPage(pageId: number): Promise<KbPageDetail> {
    const { data } = await apiClient.get<KbPageDetail>(`/kb/pages/${pageId}`);
    return data;
  },
  async createPage(payload: {
    title: string;
    color_hex?: string | null;
    content: string;
    parent_id?: number | null;
  }): Promise<KbPageDetail> {
    const { data } = await apiClient.post<KbPageDetail>('/kb/pages', payload);
    return data;
  },
  async updatePage(
    pageId: number,
    payload: {
      title?: string;
      color_hex?: string | null;
      content?: string;
      parent_id?: number | null;
    }
  ): Promise<KbPageDetail> {
    const { data } = await apiClient.patch<KbPageDetail>(`/kb/pages/${pageId}`, payload);
    return data;
  },
  async updateAccess(
    pageId: number,
    payload: { edit_policy: KbEditPolicy; allowed_editor_ids: number[] }
  ): Promise<KbPageDetail> {
    const { data } = await apiClient.put<KbPageDetail>(`/kb/pages/${pageId}/access`, payload);
    return data;
  },
  async deletePage(pageId: number): Promise<void> {
    await apiClient.delete(`/kb/pages/${pageId}`);
  },
  async getHistory(pageId: number): Promise<KbRevision[]> {
    const { data } = await apiClient.get<KbRevision[]>(`/kb/pages/${pageId}/history`);
    return data;
  },
};

export const contactsApi = {
  async list(q?: string): Promise<Contact[]> {
    const { data } = await apiClient.get<Contact[]>('/contacts', {
      params: q ? { q } : undefined,
    });
    return data;
  },
  async create(payload: ContactCreateRequest): Promise<Contact> {
    const { data } = await apiClient.post<Contact>('/contacts', payload);
    return data;
  },
  async update(contactId: number, payload: ContactUpdateRequest): Promise<Contact> {
    const { data } = await apiClient.patch<Contact>(`/contacts/${contactId}`, payload);
    return data;
  },
  async delete(contactId: number): Promise<void> {
    await apiClient.delete(`/contacts/${contactId}`);
  },
};


// =============================================================================
// 10. Уведомления, Глобальный поиск и Журнал аудита (v2.0.1)
// =============================================================================
export interface NotificationItem {
  id: number;
  event_type: string;
  title: string;
  message: string;
  entity_type: string | null;
  entity_id: number | null;
  is_read: boolean;
  created_at: string;
}

export interface NotificationListResponse {
  items: NotificationItem[];
  unread_count: number;
}

export const notificationsApi = {
  async list(limit = 30): Promise<NotificationListResponse> {
    const { data } = await apiClient.get<NotificationListResponse>('/notifications', {
      params: { limit },
    });
    return data;
  },
  async markRead(id: number): Promise<void> {
    await apiClient.post(`/notifications/${id}/read`);
  },
  async markAllRead(): Promise<void> {
    await apiClient.post('/notifications/read-all');
  },
};

export interface GlobalSearchResponse {
  duty_handovers: Array<{
    id: number;
    title: string;
    status_label: string;
    shift_started_at: string;
    snippet: string;
  }>;
  tasks: Array<{
    id: number;
    title: string;
    status_name: string;
    status_color: string;
    is_closed: boolean;
    assignee_name: string | null;
    deadline: string | null;
  }>;
  kb_pages: Array<{
    id: number;
    title: string;
    snippet: string;
  }>;
  contacts: Array<{
    id: number;
    full_name: string;
    phones: string[];
    organization: string | null;
    department: string | null;
  }>;
}

export const searchApi = {
  async search(q: string): Promise<GlobalSearchResponse> {
    const { data } = await apiClient.get<GlobalSearchResponse>('/search', { params: { q } });
    return data;
  },
};

export interface AuditLogItem {
  id: number;
  actor_id: number | null;
  actor_username: string;
  action: string;
  action_label: string;
  entity_type: string | null;
  entity_id: number | null;
  entity_label: string | null;
  ip_address: string | null;
  details: Record<string, unknown> | null;
  details_text: string | null;
  created_at: string;
}

export interface AuditLogListResponse {
  items: AuditLogItem[];
  total: number;
  limit: number;
  offset: number;
  action_options: Array<{ code: string; label: string }>;
}

export const auditApi = {
  async list(params?: {
    action?: string;
    actor_username?: string;
    date_from?: string;
    date_to?: string;
    limit?: number;
    offset?: number;
  }): Promise<AuditLogListResponse> {
    const { data } = await apiClient.get<AuditLogListResponse>('/audit', { params });
    return data;
  },
};

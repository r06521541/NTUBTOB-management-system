"""Central labels shared by production portal templates."""

PORTAL_COPY = {
    "portal": "平台",
    "display_name": "暱稱",
    "person": "人員",
    "member": "校友會成員",
    "pending_identity": "待審核",
}

# Stored codes shown to officers and admins. Unknown codes fall back to the code
# itself so a new database value never breaks a page.
PERSON_STATUS_LABELS = {
    "pending": "待確認",
    "active": "啟用中",
    "inactive": "非活躍",
    "disabled": "已停用",
    "blocked": "已拒絕",
}
IDENTITY_STATUS_LABELS = {
    "pending": "待處理",
    "linked": "已連結",
    "disabled": "已停用",
    "blocked": "已拒絕",
}
QUALIFICATION_LABELS = {
    "team_player": "正式球員",
    "guest_player": "客座球員",
    "affiliate": "校友／親友",
    "staff": "隊務人員",
}
EVENT_STATUS_LABELS = {
    "draft": "草稿",
    "published": "已發布",
    "cancelled": "已取消",
}
QUALIFICATION_STATUS_LABELS = {"active": "有效", "revoked": "已撤銷"}
AUDIT_ACTION_LABELS = {
    "identity_pending": "收到登入申請",
    "identity_linked": "連結隊員",
    "identity_ignored": "略過申請",
    "identity_unignored": "取消略過",
    "identity_unlinked": "解除連結",
    "identity_remapped": "改連到其他隊員",
    "identity_disabled": "停用登入方式",
    "identity_enabled": "恢復登入方式",
    "identity_rejected": "拒絕申請",
    "identity_unblocked": "解除拒絕",
    "identity_blocked": "拒絕登入方式",
    "person_approved": "核可為隊員",
    "person_profile_updated": "更新資料",
    "access_changed": "變更權限",
    "status_changed": "變更狀態",
    "qualification_granted": "給予資格",
    "qualification_revoked": "撤銷資格",
    "qualification_restored": "恢復資格",
    "review_message_sent": "回覆申請者",
    "review_closed": "結束審核對話",
    "review_redacted": "遮蔽對話內容",
    "member_backfilled": "補建成員資料",
}
LABEL_MAPS = {
    "person_status": PERSON_STATUS_LABELS,
    "identity_status": IDENTITY_STATUS_LABELS,
    "qualification": QUALIFICATION_LABELS,
    "qualification_status": QUALIFICATION_STATUS_LABELS,
    "event_status": EVENT_STATUS_LABELS,
    "audit_action": AUDIT_ACTION_LABELS,
}


def portal_label(value, kind):
    """Return the Chinese label for a stored code, or the code when unmapped."""
    return LABEL_MAPS[kind].get(value, value)


def clock_with_colon(value):
    """Turn the stored "HHMM" end time into "HH:MM"; leave anything else alone."""
    text = str(value)
    if len(text) == 4 and text.isdigit():
        return f"{text[:2]}:{text[2:]}"
    return text


def event_time_range(start, end):
    """Show the end date only when an event does not finish on the day it starts."""
    text = start.strftime("%H:%M")
    if end is None:
        return text
    if end.date() == start.date():
        return f"{text}–{end.strftime('%H:%M')}"
    return f"{text}–{end.month}/{end.day} {end.strftime('%H:%M')}"


def local_datetime(value, timezone, fmt="%Y/%m/%d %H:%M"):
    """Format an aware datetime in the team's timezone; pass other values through."""
    if hasattr(value, "astimezone") and getattr(value, "tzinfo", None) is not None:
        return value.astimezone(timezone).strftime(fmt)
    if hasattr(value, "strftime"):
        return value.strftime(fmt)
    return value

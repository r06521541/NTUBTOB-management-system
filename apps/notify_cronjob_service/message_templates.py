successful_execution = "已成功完成此次任務"

run_future_game_announcement = "【系統警示】每週賽程發送失敗：{impact}\n{result}"
weekly_fallback_sent = "群組已改發「本週賽程暫時讀不到」。"
weekly_fallback_failed = "群組沒收到本週賽程。"
run_future_game_announcement_successful = f"每週賽程 -- {successful_execution}"

run_game_attendance_count = "【系統警示】出席統計失敗：幹部沒收到出席統計。\n{result}"
run_game_attendance_count_successful = f"出席統計 -- {successful_execution}"


def attendance_count(
    game_label: str, attendance: dict, unreplied, reply_labels: dict
) -> str:
    """B2: ``【出席統計】`` with one line per reply type, then the unreplied."""
    lines = [f"【出席統計】{game_label}"]
    for reply, label in reply_labels.items():
        people = attendance.get(reply) or []
        if people:
            names = "、".join(person.name for person in people)
            lines.append(f"{label} {len(people)} 人：{names}")
    if unreplied is not None:
        lines.append(f"尚未回覆 {unreplied} 人")
    elif len(lines) == 1:
        lines.append("目前還沒有人回覆")
    return "\n".join(lines)


run_attendance_nudges = (
    "【系統警示】出席提醒失敗：未回覆提醒和人數警示可能沒發出。\n{result}"
)
run_attendance_nudges_successful = (
    "出席提醒 -- 已發出 {reminders} 則未回覆提醒、{alerts} 則人數警示"
)

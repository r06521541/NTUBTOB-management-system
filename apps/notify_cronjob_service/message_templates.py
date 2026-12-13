successful_execution = "已成功完成此次任務"

run_future_game_announcement = "未來賽程通知 -- {result}"
run_future_game_announcement_successful = run_future_game_announcement.format(
    result=successful_execution
)

run_game_attendance_count = "出賽人數統計 -- {result}"
run_game_attendance_count_successful = run_game_attendance_count.format(
    result=successful_execution
)

run_attendance_nudges = "出席提醒 -- {result}"
run_attendance_nudges_successful = run_attendance_nudges.format(
    result="已發出 {reminders} 則未回覆提醒、{alerts} 則人數警示"
)

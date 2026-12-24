import logging
import threading

import requests

from ..models.discord_webhooks import DiscordWebhook
from ..notify.notify_helper import NotifyHelper

notify_api = "https://discord.com/api/webhooks"

_notify_announcement_webhook_id = 2
_notify_management_webhook_id = 5
_notify_alarm_log_webhook_id = 3

logger = logging.getLogger(__name__)

failure_message = "【系統警示】Discord 通知失敗：找不到 webhook {webhook_id}，下面這則沒發出去。\n{content}"


class DiscordNotifyHelper(NotifyHelper):
    def _notify(self, webhook_id: int, content: str):
        identifier = DiscordWebhook.search_by_id(webhook_id)

        if not identifier or len(identifier) == 0:
            self.notify_alarm_log(
                failure_message.format(webhook_id=webhook_id, content=content)
            )
        else:
            data = {"content": content}
            request = requests.post(
                notify_api + "/" + identifier, data=data, timeout=10
            )
            request.close()

    def notify_alarm_log(self, message: str):
        self._notify(_notify_alarm_log_webhook_id, message)

    def notify_successful_log(self, message: str):
        # Routine success records stay in the service log, not Discord.
        logger.info(message)

    def notify_announcement(self, message: str):
        self._notify(_notify_announcement_webhook_id, message)

    def notify_management_message(self, message: str):
        self._notify(_notify_management_webhook_id, message)

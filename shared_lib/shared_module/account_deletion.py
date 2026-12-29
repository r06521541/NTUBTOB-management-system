"""An account deletion request is a durable intent, never deletion fulfillment."""

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Protocol
from uuid import UUID

from .mobile_api import InvalidArgument, MobileApiError, MobilePrincipal


class AccountDeletionUnavailable(MobileApiError):
    retryable = False

    def __init__(self):
        super().__init__("account deletion request service is unavailable")


@dataclass(frozen=True)
class AccountDeletionRequest:
    id: str
    requested_at: datetime

    def public(self) -> dict:
        return {
            "id": self.id,
            "status": "requested",
            "requested_at": self.requested_at.astimezone(timezone.utc)
            .isoformat()
            .replace("+00:00", "Z"),
        }


class AccountDeletionStore(Protocol):
    def status(self, principal: MobilePrincipal) -> AccountDeletionRequest | None: ...

    def request(self, principal: MobilePrincipal) -> AccountDeletionRequest: ...

    def outcome(self, request_id: str) -> str: ...


def _canonical_uuid(value: object) -> bool:
    try:
        return isinstance(value, str) and len(value) == 36 and str(UUID(value)) == value
    except ValueError:
        return False


class AccountDeletionService:
    def __init__(self, repository: AccountDeletionStore):
        self.repository = repository

    def status(self, principal: MobilePrincipal) -> dict:
        record = self.repository.status(principal)
        return {"request": None if record is None else record.public()}

    def outcome(self, request_id: object) -> dict:
        """Tell a signed-out device whether its own request was carried out.

        Deletion removes every session, so the random receipt ID is the only
        thing the device still holds. The answer names no person or account.
        """
        if not _canonical_uuid(request_id):
            raise InvalidArgument("canonical UUID deletion request id required")
        return {"status": self.repository.outcome(request_id)}

    def request(
        self, principal: MobilePrincipal, confirmed: object, idempotency_key: object
    ) -> dict:
        if confirmed is not True:
            raise InvalidArgument("explicit confirmation required")
        if not _canonical_uuid(idempotency_key):
            raise InvalidArgument("canonical UUID Idempotency-Key required")
        # The only valid command has a constant body. One durable request per
        # Person therefore deduplicates every key and every device, without
        # retaining keys or depending on short-lived session replay records.
        return {"request": self.repository.request(principal).public()}

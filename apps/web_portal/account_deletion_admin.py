"""Web Portal composition for administrator-run account deletion (DEC-116)."""

import os
from typing import Callable, Mapping, Optional

APPLE_CLIENT_ID_ENV = "MOBILE_API_APPLE_AUDIENCE"
APPLE_CLIENT_SECRET_ENV = "MOBILE_API_APPLE_CLIENT_SECRET"
APPLE_CREDENTIAL_KEY_ENV = "MOBILE_API_APPLE_PROVIDER_CREDENTIAL_KEY"

# Fixed, non-sensitive explanations for AccountDeletionError codes.
ERROR_MESSAGES = {
    "request_not_found": "找不到這筆刪除申請，可能已經處理完成。",
    "self_deletion_not_allowed": "不能由本人執行自己的刪除申請，請由其他管理員處理。",
    "active_admin_required": "需要有效的管理員身分才能執行刪除。",
    "apple_revocation_not_configured": "此帳號使用 Apple 登入，但 Portal 尚未設定 Apple 撤銷，未做任何變更。",
    "apple_revocation_failed": "Apple 撤銷授權失敗，未做任何變更，請稍後重試。",
    "apple_credentials_changed": "執行期間 Apple 登入狀態有變動，未做任何變更，請重新執行。",
}


def apple_revoke_from_environment(
    environment: Optional[Mapping[str, str]] = None,
    *,
    revoker_factory: Optional[Callable[[], object]] = None,
):
    """Return a revoke(encrypted_token) callable, or None when not configured."""
    values = os.environ if environment is None else environment
    client_id = values.get(APPLE_CLIENT_ID_ENV, "")
    client_secret = values.get(APPLE_CLIENT_SECRET_ENV, "")
    key = values.get(APPLE_CREDENTIAL_KEY_ENV, "")
    if not (client_id and client_secret and key):
        return None
    from cryptography.fernet import Fernet

    cipher = Fernet(key.encode("ascii"))
    if revoker_factory is None:
        from shared_module.apple_token_revocation import AppleTokenRevoker

        revoker_factory = AppleTokenRevoker
    revoker = revoker_factory()

    def revoke(encrypted_token: bytes) -> None:
        token = cipher.decrypt(encrypted_token).decode("ascii")
        if (
            revoker.revoke(
                client_id=client_id, client_secret=client_secret, token=token
            )
            != "succeeded"
        ):
            raise RuntimeError("apple_revocation_not_confirmed")

    return revoke

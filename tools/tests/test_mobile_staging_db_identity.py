import unittest

from tools.mobile_staging_contract import (
    DatabaseIdentity,
    StagingContractError,
    validate_database_identity,
)

PROVIDER = "external"
RESOURCE = "dedicated-staging-db"
POOLER = "@pooler.example.invalid:5432/postgres"


class SharedPoolerIdentityTest(unittest.TestCase):
    def identity(self, user: str, password: str) -> DatabaseIdentity:
        return DatabaseIdentity.from_url(
            f"postgresql://{user}:{password}{POOLER}", PROVIDER, RESOURCE
        )

    def test_user_name_separates_tenants_and_password_is_ignored(self):
        staging = self.identity("postgres.stagingref", "secret-a")
        rotated = self.identity("postgres.stagingref", "secret-b")
        production = self.identity("postgres.productionref", "x")
        self.assertEqual(staging.fingerprint, rotated.fingerprint)
        self.assertNotEqual(staging.fingerprint, production.fingerprint)

    def test_production_tenant_on_shared_pooler_is_forbidden(self):
        staging = self.identity("postgres.stagingref", "secret-a")
        production = self.identity("postgres.productionref", "x")
        with self.assertRaisesRegex(
            StagingContractError, "Production database is forbidden"
        ):
            validate_database_identity(
                f"postgresql://postgres.productionref:other{POOLER}",
                staging.fingerprint,
                production.fingerprint,
                PROVIDER,
                RESOURCE,
            )
        self.assertEqual(
            validate_database_identity(
                f"postgresql://postgres.stagingref:secret-b{POOLER}",
                staging.fingerprint,
                production.fingerprint,
                PROVIDER,
                RESOURCE,
            ),
            staging,
        )


if __name__ == "__main__":
    unittest.main()

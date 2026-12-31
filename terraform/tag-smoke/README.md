# Retired bootstrap tag operation

The cleanup already ran. The retained workspace records the original state
history and stays in the backup inventory. This root contains no Azure data
sources, managed resources or tag writes.

Before reconciliation verify the last applied operation was Delete. Review
a plan that forgets the completed action without destroying anything in
Azure. Remove obsolete workspace inputs and federation settings. Reject
any plan that proposes a create, update, delete or replacement. After the
state transition repeat the plan and verify zero changes and a successful
health assessment. Do not re-enable the obsolete identity.

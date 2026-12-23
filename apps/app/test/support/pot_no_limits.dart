import 'chat_fixtures.dart';
import 'harness.dart';

/// Butler may start work, on a Gateway that lets both limits be turned off.
/// [money] and [tokens] are its limits as saved.
PotProfileFixture noLimitsProfile({
  int? money = 20000000,
  int? tokens = 2000000,
}) {
  final fixture = PotProfileFixture();
  fixture.pot = {
    ...fixture.pot,
    'permissions': {
      ...fixture.pot['permissions']! as Map<String, Object?>,
      'reach': 'work',
      'budgetMoneyMonthMicros': money,
      'budgetTokensDay': tokens,
    },
    'budgetLeft': {'moneyMicros': money, 'tokens': tokens},
  };
  return fixture;
}

/// [fixture]'s Gateway, announcing `features.potNoLimits` unless [supported]
/// is false (an older Gateway).
FakeGateway noLimitsGateway(ChatFixture fixture, {bool supported = true}) =>
    fixture.install(
      FakeGateway(capabilities: capabilitiesJson(potNoLimits: supported)),
    );

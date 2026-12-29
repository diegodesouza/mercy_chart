import 'package:material_ui/material_ui.dart';

import 'models/prize_config.dart';

/// Curated emojis and starter ideas used in profile and prize setup.
abstract final class MercyPresets {
  static const List<String> avatarEmojis = [
    '🌟',
    '🐻',
    '🦊',
    '🦁',
    '🐼',
    '🦄',
    '🦕',
    '🚀',
    '🌈',
    '🌻',
    '🐢',
    '🦋',
  ];

  static const List<String> prizeEmojis = [
    '🍦',
    '🎮',
    '🎬',
    '🧩',
    '📚',
    '🎨',
    '🛝',
    '🚲',
    '🍕',
    '🎁',
    '⭐',
    '🏖️',
  ];

  static const List<PrizeConfig> quickPrizeIdeas = [
    PrizeConfig(
      id: '00000000-0000-4000-8000-000000000101',
      name: 'Ice cream treat',
      emoji: '🍦',
      category: PrizeCategory.treat,
      colorValue: 0xFFE09132,
      period: PrizePeriod.daily,
    ),
    PrizeConfig(
      id: '00000000-0000-4000-8000-000000000102',
      name: 'Extra story time',
      emoji: '📚',
      category: PrizeCategory.activity,
      colorValue: 0xFF3D7EA6,
      period: PrizePeriod.daily,
    ),
    PrizeConfig(
      id: '00000000-0000-4000-8000-000000000103',
      name: 'Family movie night',
      emoji: '🎬',
      category: PrizeCategory.outing,
      colorValue: 0xFF7A68A6,
      period: PrizePeriod.weekly,
    ),
    PrizeConfig(
      id: '00000000-0000-4000-8000-000000000104',
      name: 'Park adventure',
      emoji: '🛝',
      category: PrizeCategory.outing,
      colorValue: 0xFF5C8D5E,
      period: PrizePeriod.weekly,
    ),
    PrizeConfig(
      id: '00000000-0000-4000-8000-000000000105',
      name: '30 min game time',
      emoji: '🎮',
      category: PrizeCategory.screenTime,
      colorValue: 0xFF2D7D6F,
      period: PrizePeriod.daily,
    ),
  ];

  static const List<({String title, String body, IconData icon})>
  corePrinciples = [
    (
      title: 'Calm Parenting',
      body: 'Place an X calmly and matter-of-factly. Focus on the choice, not the child.',
      icon: Icons.spa_outlined,
    ),
    (
      title: 'Consistent Boundaries',
      body: 'Keep expectations simple and predictable: 3 Xs means no prize this cycle.',
      icon: Icons.balance_outlined,
    ),
    (
      title: 'Empowerment Through Choice',
      body: 'Help children see that each choice shapes the outcome and builds responsibility.',
      icon: Icons.explore_outlined,
    ),
    (
      title: 'Positive Focus',
      body: 'Celebrate earning the prize and start fresh together whenever needed.',
      icon: Icons.wb_sunny_outlined,
    ),
  ];
}

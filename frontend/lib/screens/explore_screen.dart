import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../providers/navigation_provider.dart';
import '../widgets/async_states.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// A category or popular service. [query] is the prompt sent to the normal
/// AI search on the Home tab.
class ExploreItem {
  const ExploreItem(this.label, this.icon, this.query);

  final String label;
  final IconData icon;
  final String query;
}

const kExploreCategories = <ExploreItem>[
  ExploreItem(
    'Electrician',
    PhosphorIconsRegular.lightning,
    'I need an electrician near me',
  ),
  ExploreItem('Plumber', PhosphorIconsRegular.pipe, 'I need a plumber near me'),
  ExploreItem('AC repair', PhosphorIconsRegular.snowflake, 'AC repair near me'),
  ExploreItem(
    'Carpenter',
    PhosphorIconsRegular.hammer,
    'I need a carpenter near me',
  ),
  ExploreItem('Painter', PhosphorIconsRegular.paintRoller, 'House painter near me'),
  ExploreItem(
    'Cleaning',
    PhosphorIconsRegular.broom,
    'Home cleaning service near me',
  ),
  ExploreItem('Mechanic', PhosphorIconsRegular.car, 'Car mechanic near me'),
  ExploreItem(
    'Restaurants',
    PhosphorIconsRegular.forkKnife,
    'Good restaurant near me',
  ),
  ExploreItem('Gyms', PhosphorIconsRegular.barbell, 'Gym near me'),
  ExploreItem('Pharmacy', PhosphorIconsRegular.pill, 'Pharmacy near me'),
  ExploreItem('Salon', PhosphorIconsRegular.scissors, 'Hair salon near me'),
  ExploreItem('Tutor', PhosphorIconsRegular.graduationCap, 'Home tutor near me'),
];

const kPopularServices = <ExploreItem>[
  ExploreItem(
    'AC repair in G-13 Islamabad',
    PhosphorIconsRegular.snowflake,
    'AC repair in G-13 Islamabad',
  ),
  ExploreItem(
    'Electrician in Bahria Town Rawalpindi',
    PhosphorIconsRegular.lightning,
    'I need an electrician in Bahria Town Rawalpindi to fix a faulty circuit',
  ),
  ExploreItem(
    'Biryani restaurant near me',
    PhosphorIconsRegular.forkKnife,
    'Biryani restaurant near me',
  ),
  ExploreItem(
    'Ice cream shop nearby',
    PhosphorIconsRegular.iceCream,
    'Ice cream shop nearby',
  ),
  ExploreItem(
    'Plumber in F-8 Islamabad',
    PhosphorIconsRegular.pipe,
    'Plumber chahiye F-8 Islamabad',
  ),
];

/// Explore tab: category grid and popular services. Each one fills the
/// Home prompt and runs the normal AI search.
class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final columns = Responsive.value(context, mobile: 3, tablet: 4, desktop: 6);

    return PageFrame(
      title: 'Explore',
      children: [
        Text(
          'Pick a service and we will search for providers. Add your area on '
          'the Home tab, or turn on "Use my current location".',
          style: text.bodyMedium!.copyWith(color: c.textMuted),
        ),
        const SectionLabel('Categories'),
        GridView.count(
          crossAxisCount: columns,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: AppSpacing.sm,
          crossAxisSpacing: AppSpacing.sm,
          childAspectRatio: 1,
          children: [
            for (final item in kExploreCategories)
              _CategoryTile(
                item: item,
                onTap: () => runSearch(ref, item.query),
              ),
          ],
        ),
        const SectionLabel('Popular services'),
        AppCard(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Column(
            children: [
              for (var i = 0; i < kPopularServices.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  key: ValueKey('popular-$i'),
                  leading: IconTile(icon: kPopularServices[i].icon, size: 36),
                  title: Text(
                    kPopularServices[i].label,
                    style: text.titleSmall,
                  ),
                  trailing: Icon(
                    PhosphorIconsRegular.arrowRight,
                    size: 18,
                    color: c.primary,
                  ),
                  onTap: () => runSearch(ref, kPopularServices[i].query),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.item, required this.onTap});

  final ExploreItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: 'Search ${item.label}',
      excludeSemantics: true,
      child: AppCard(
        padding: const EdgeInsets.all(AppSpacing.xs),
        radius: AppRadii.md,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconTile(icon: item.icon, size: 40),
            const SizedBox(height: AppSpacing.xs),
            Text(
              item.label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.labelMedium,
            ),
          ],
        ),
      ),
    );
  }
}

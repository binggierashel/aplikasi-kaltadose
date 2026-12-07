import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

class MenuGridItem {
  const MenuGridItem({
    required this.route,
    required this.label,
    required this.icon,
    required this.pastelBg,
    required this.iconColor,
    this.isMoreGrid = false,
    this.badgeCount = 0,
  });

  final String route;
  final String label;
  final IconData icon;
  final Color pastelBg;
  final Color iconColor;
  final bool isMoreGrid;
  final int badgeCount;
}

class KaltaMenuGrid extends StatelessWidget {
  const KaltaMenuGrid({
    super.key,
    required this.items,
    required this.onSelect,
    this.columns = 4,
    this.spacing = 10,
  });

  final List<MenuGridItem> items;
  final ValueChanged<String> onSelect;
  final int columns;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (int i = 0; i < items.length; i += columns) {
      final rowItems = items.sublist(
        i,
        (i + columns > items.length) ? items.length : i + columns,
      );
      if (rows.isNotEmpty) {
        rows.add(SizedBox(height: spacing));
      }
      rows.add(
        Row(
          children: [
            for (int c = 0; c < columns; c++) ...[
              if (c > 0) SizedBox(width: spacing),
              Expanded(
                child: c < rowItems.length
                    ? MenuGridTile(
                        item: rowItems[c],
                        onTap: () => onSelect(rowItems[c].route),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
    }

    return Column(children: rows);
  }
}

class MenuGridTile extends StatelessWidget {
  const MenuGridTile({
    super.key,
    required this.item,
    required this.onTap,
  });

  final MenuGridItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 86),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x081A2B3C),
            blurRadius: 18,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          splashColor: item.pastelBg.withValues(alpha: 0.5),
          highlightColor: item.pastelBg.withValues(alpha: 0.25),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (item.isMoreGrid)
                      _MoreDotsIcon(
                        primary: item.iconColor,
                        secondary: item.pastelBg,
                      )
                    else
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: item.pastelBg,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          item.icon,
                          size: 21,
                          color: item.iconColor,
                        ),
                      ),
                    if (item.badgeCount > 0)
                      Positioned(
                        right: -3,
                        top: -3,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF5A5A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.white,
                              width: 1.5,
                            ),
                          ),
                          child: Text(
                            item.badgeCount > 9 ? '9+' : '${item.badgeCount}',
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: AppColors.white,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: AppFonts.dmSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MoreDotsIcon extends StatelessWidget {
  const _MoreDotsIcon({
    required this.primary,
    required this.secondary,
  });

  final Color primary;
  final Color secondary;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      height: 38,
      child: Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _dot(primary),
                  _dot(secondary),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _dot(secondary),
                  _dot(primary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(Color color) {
    return Container(
      width: 10.5,
      height: 10.5,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3.8),
      ),
    );
  }
}

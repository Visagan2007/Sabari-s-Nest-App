import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/bouncing_button.dart';
import 'ticket_styles.dart';

class RaiseTicketForm extends StatelessWidget {
  const RaiseTicketForm({
    super.key,
    required this.categories,
    required this.selectedCategoryName,
    required this.onSelectCategory,
    required this.selectedPresetIndex,
    required this.onApplyPreset,
    required this.presetInfoKey,
    required this.userRoom,
    required this.selectedLocation,
    required this.onSelectLocation,
    required this.customLocationController,
    required this.selectedPriority,
    required this.onSelectPriority,
    required this.titleController,
    required this.descController,
    required this.isSubmitting,
    required this.submissionUncertain,
    required this.onSubmit,
  });

  final List<Map<String, dynamic>> categories;
  final String selectedCategoryName;
  final void Function(String name, String? id) onSelectCategory;
  final int? selectedPresetIndex;
  final void Function(TicketPreset preset, int index) onApplyPreset;
  final GlobalKey presetInfoKey;
  final String? userRoom;
  final String selectedLocation;
  final ValueChanged<String> onSelectLocation;
  final TextEditingController customLocationController;
  final String selectedPriority;
  final ValueChanged<String> onSelectPriority;
  final TextEditingController titleController;
  final TextEditingController descController;
  final bool isSubmitting;
  final bool submissionUncertain;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isDark = palette.isDark;
    final bottomInset = MediaQuery.sizeOf(context).width >= 1000 ? 24.0 : 100.0;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      padding: EdgeInsetsDirectional.fromSTEB(20, 16, 20, bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MotionEntrance(
            index: 0,
            child: Text(
              'Category *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: palette.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 0,
            child: _CategoryGrid(
              categories: categories,
              selectedCategoryName: selectedCategoryName,
              onSelectCategory: onSelectCategory,
            ),
          ),
          const SizedBox(height: 20),

          // Quick Issue Presets Title & Accessible (i) Button
          MotionEntrance(
            index: 1,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    'Quick Issue Presets',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: palette.ink900,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: presetInfoKey,
                  tooltip: 'Quick preset info',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: () =>
                      showTicketPresetsTooltip(context, presetInfoKey),
                  icon: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: palette.brand700.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: palette.brand700.withValues(alpha: 0.35),
                        width: 1,
                      ),
                    ),
                    child: Icon(
                      Icons.info_rounded,
                      size: 14,
                      color: palette.brand700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),

          // Presets Carousel
          MotionEntrance(
            index: 2,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: List.generate(ticketPresets.length, (i) {
                  final preset = ticketPresets[i];
                  final isSelected = selectedPresetIndex == i;
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: BouncingButton(
                      minTapTargetSize: const Size(48, 48),
                      focusBorderRadius: BorderRadius.circular(12),
                      onTap: () => onApplyPreset(preset, i),
                      child: Semantics(
                        selected: isSelected,
                        inMutuallyExclusiveGroup: true,
                        label: preset.label,
                        child: ExcludeSemantics(
                          child: AnimatedContainer(
                            duration: AppMotion.durationOf(
                              context,
                              AppMotion.micro,
                            ),
                            curve: AppMotion.enter,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? (isDark
                                        ? const Color(0xFF1E2D25)
                                        : palette.mint100)
                                  : palette.surface0,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? palette.brand700
                                    : palette.borderCard,
                                width: 1.2,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  preset.emoji,
                                  style: const TextStyle(fontSize: 14),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  preset.label,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: isSelected
                                        ? palette.brand700
                                        : palette.ink700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
          const SizedBox(height: 20),

          MotionEntrance(
            index: 3,
            child: Text(
              'Location *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: palette.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 3,
            child: _LocationSelector(
              userRoom: userRoom,
              selectedLocation: selectedLocation,
              onSelectLocation: onSelectLocation,
              customLocationController: customLocationController,
            ),
          ),
          const SizedBox(height: 20),

          MotionEntrance(
            index: 4,
            child: Text(
              'Priority Level *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: palette.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 4,
            child: _PrioritySelector(
              selectedPriority: selectedPriority,
              onSelectPriority: onSelectPriority,
            ),
          ),
          const SizedBox(height: 20),

          MotionEntrance(
            index: 5,
            child: Text(
              'Complaint Title *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: palette.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 5,
            child: TextField(
              controller: titleController,
              style: TextStyle(fontSize: 14, color: palette.ink900),
              decoration: InputDecoration(
                hintText: 'e.g. Washroom tap is continuously leaking',
                hintStyle: TextStyle(color: palette.ink500, fontSize: 13),
                filled: true,
                fillColor: palette.surface0,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: palette.borderCard),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: palette.borderCard),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: palette.brand700, width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),

          MotionEntrance(
            index: 6,
            child: Text(
              'Detailed Description *',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: palette.ink900,
              ),
            ),
          ),
          const SizedBox(height: 8),
          MotionEntrance(
            index: 6,
            child: TextField(
              controller: descController,
              maxLines: 4,
              style: TextStyle(fontSize: 13.5, color: palette.ink900),
              decoration: InputDecoration(
                hintText: 'Please provide extra details (e.g. Which tap? When did it start? Specific floor/room details...)',
                hintStyle: TextStyle(color: palette.ink500, fontSize: 12.5),
                filled: true,
                fillColor: palette.surface0,
                contentPadding: const EdgeInsets.all(16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: palette.borderCard),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: palette.borderCard),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: palette.brand700, width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),

          MotionEntrance(
            index: 7,
            child: SizedBox(
              width: double.infinity,
              child: BouncingButton(
                semanticLabel: isSubmitting
                    ? 'Submitting complaint ticket'
                    : 'Submit Complaint Ticket',
                excludeChildSemantics: true,
                minTapTargetSize: const Size(48, 52),
                onTap: (isSubmitting || submissionUncertain) ? null : onSubmit,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 52),
                  padding: const EdgeInsets.symmetric(
                    vertical: 12,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: isDark
                          ? const [Color(0xFF2E7D32), Color(0xFF1B5E20)]
                          : [AppColors.brand700, const Color(0xFF2E7D32)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: palette.brand700.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: MotionSwitcher(
                      child: isSubmitting
                          ? const SizedBox(
                              key: ValueKey('submitting'),
                              width: 22,
                              height: 22,
                              child: MotionProgress(
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                  semanticsLabel: 'Submitting complaint ticket',
                                ),
                              ),
                            )
                          : const Row(
                              key: ValueKey('idle'),
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.send_rounded,
                                  color: Colors.white,
                                  size: 18,
                                ),
                                SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    'Submit Complaint Ticket',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({
    required this.categories,
    required this.selectedCategoryName,
    required this.onSelectCategory,
  });

  final List<Map<String, dynamic>> categories;
  final String selectedCategoryName;
  final void Function(String name, String? id) onSelectCategory;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Wrap(
      spacing: 7,
      runSpacing: 8,
      children: categories.map((cat) {
        final catName = (cat['name'] ?? '').toString().trim();
        if (catName.isEmpty) return const SizedBox.shrink();
        final isSelected =
            selectedCategoryName.toLowerCase() == catName.toLowerCase();
        final icon = ticketCategoryIcon(catName);
        final color = ticketCategoryColor(palette, catName);

        return BouncingButton(
          minTapTargetSize: const Size(48, 48),
          focusBorderRadius: BorderRadius.circular(12),
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onSelectCategory(catName, cat['id']?.toString());
          },
          child: Semantics(
            selected: isSelected,
            inMutuallyExclusiveGroup: true,
            label: catName,
            child: ExcludeSemantics(
              child: AnimatedContainer(
                duration: AppMotion.durationOf(context, AppMotion.micro),
                curve: AppMotion.enter,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? color.withValues(alpha: 0.15)
                      : palette.surface0,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected ? color : palette.borderCard,
                    width: 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      icon,
                      size: 15,
                      color: isSelected ? color : palette.ink500,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        catName,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isSelected ? color : palette.ink700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _LocationSelector extends StatelessWidget {
  const _LocationSelector({
    required this.userRoom,
    required this.selectedLocation,
    required this.onSelectLocation,
    required this.customLocationController,
  });

  final String? userRoom;
  final String selectedLocation;
  final ValueChanged<String> onSelectLocation;
  final TextEditingController customLocationController;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final roomLabel = userRoom != null ? 'Room $userRoom' : 'My Room';
    final locations = [
      roomLabel,
      'Washroom',
      'Corridor / Floor',
      'Mess Hall',
      'Other',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 8,
          children: locations.map((loc) {
            final isSelected = selectedLocation == loc;
            return BouncingButton(
              minTapTargetSize: const Size(48, 48),
              focusBorderRadius: BorderRadius.circular(20),
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                onSelectLocation(loc);
              },
              child: Semantics(
                selected: isSelected,
                inMutuallyExclusiveGroup: true,
                label: loc,
                child: ExcludeSemantics(
                  child: AnimatedContainer(
                    duration: AppMotion.durationOf(context, AppMotion.micro),
                    curve: AppMotion.enter,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? palette.brand700.withValues(alpha: 0.15)
                          : palette.surface0,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isSelected
                            ? palette.brand700
                            : palette.borderCard,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          loc == roomLabel
                              ? Icons.hotel_rounded
                              : Icons.location_on_outlined,
                          size: 14,
                          color: isSelected ? palette.brand700 : palette.ink500,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            loc,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isSelected
                                  ? palette.brand700
                                  : palette.ink700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        if (selectedLocation == 'Other') ...[
          const SizedBox(height: 10),
          TextField(
            controller: customLocationController,
            style: TextStyle(fontSize: 13, color: palette.ink900),
            decoration: InputDecoration(
              hintText: 'Specify location (e.g. 2nd Floor Balcony, Gym Area)',
              hintStyle: TextStyle(color: palette.ink500, fontSize: 12.5),
              filled: true,
              fillColor: palette.surface0,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: palette.borderCard),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: palette.borderCard),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PrioritySelector extends StatelessWidget {
  const _PrioritySelector({
    required this.selectedPriority,
    required this.onSelectPriority,
  });

  final String selectedPriority;
  final ValueChanged<String> onSelectPriority;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    const priorities = ['Low', 'Medium', 'High', 'Urgent'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final scaler = MediaQuery.textScalerOf(context);
            final useTwoByTwo = constraints.maxWidth < scaler.scale(300);
            if (useTwoByTwo) {
              final tileWidth = ((constraints.maxWidth - 8) / 2)
                  .floorToDouble();
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: priorities
                    .map(
                      (p) => SizedBox(
                        width: math.max(0.0, tileWidth),
                        child: _PriorityOption(
                          priority: p,
                          isSelected: selectedPriority == p,
                          onSelect: () => onSelectPriority(p),
                        ),
                      ),
                    )
                    .toList(),
              );
            }
            return Row(
              children: priorities
                  .map(
                    (p) => Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: _PriorityOption(
                          priority: p,
                          isSelected: selectedPriority == p,
                          onSelect: () => onSelectPriority(p),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            );
          },
        ),
        if (selectedPriority == 'Urgent') ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.pink100,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: palette.statusDanger.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: palette.statusDanger,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Urgent alerts are dispatched immediately to maintenance leads. Please use only for safety hazards, sparking, or water flooding.',
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.statusDanger,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _PriorityOption extends StatelessWidget {
  const _PriorityOption({
    required this.priority,
    required this.isSelected,
    required this.onSelect,
  });

  final String priority;
  final bool isSelected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = ticketPriorityColor(palette, priority);
    return BouncingButton(
      minTapTargetSize: const Size(48, 48),
      focusBorderRadius: BorderRadius.circular(10),
      onTap: () {
        unawaited(HapticFeedback.selectionClick());
        onSelect();
      },
      child: Semantics(
        selected: isSelected,
        inMutuallyExclusiveGroup: true,
        label: priority,
        child: ExcludeSemantics(
          child: AnimatedContainer(
            duration: AppMotion.durationOf(context, AppMotion.micro),
            curve: AppMotion.enter,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            decoration: BoxDecoration(
              color: isSelected
                  ? color.withValues(alpha: 0.15)
                  : palette.surface0,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? color : palette.borderCard,
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: Center(
              child: Text(
                priority,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  color: isSelected ? color : palette.ink700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void showTicketPresetsTooltip(BuildContext context, GlobalKey infoKey) {
  unawaited(HapticFeedback.lightImpact());
  final renderBox = infoKey.currentContext?.findRenderObject() as RenderBox?;
  final offset = renderBox?.localToGlobal(Offset.zero) ?? const Offset(60, 250);
  final size = renderBox?.size ?? const Size(48, 48);

  final mediaQuery = MediaQuery.of(context);
  final screenWidth = mediaQuery.size.width;
  final screenHeight = mediaQuery.size.height;
  final scaler = mediaQuery.textScaler;
  final topSafe = mediaQuery.padding.top + 8.0;
  final bottomSafe = mediaQuery.padding.bottom + 8.0;
  final palette = AppPalette.of(context);
  final isDark = palette.isDark;

  const double horizontalMargin = 20.0;
  final double cardWidth = math.min(
    420.0,
    math.max(120.0, screenWidth - (horizontalMargin * 2)),
  );
  final double iconCenterX = offset.dx + (size.width / 2);
  final double cardLeft = (iconCenterX - (cardWidth / 2)).clamp(
    horizontalMargin,
    math.max(horizontalMargin, screenWidth - horizontalMargin - cardWidth),
  );
  final double relativeX = (iconCenterX - cardLeft).clamp(
    16.0,
    cardWidth - 16.0,
  );
  final double alignX = ((relativeX / cardWidth) * 2.0) - 1.0;

  final double estimatedTooltipHeight = math.min(
    screenHeight - topSafe - bottomSafe,
    math.max(115.0, scaler.scale(115.0)),
  );
  final bool showAbove =
      (offset.dy + size.height + 8 + estimatedTooltipHeight) >
      (screenHeight - bottomSafe);
  final double rawTop = showAbove
      ? (offset.dy - estimatedTooltipHeight - 8)
      : (offset.dy + size.height + 8);
  final double maxTop = math.max(
    topSafe,
    screenHeight - bottomSafe - estimatedTooltipHeight,
  );
  final double tooltipTop = rawTop.clamp(topSafe, maxTop);
  final double alignY = showAbove ? 1.0 : -1.0;

  final baseBgColor = isDark
      ? const Color(0xFF1E2D25)
      : const Color(0xFF263D36);
  final borderColor =
      (isDark ? const Color(0xFF81C784) : const Color(0xFF83BBAE)).withValues(
        alpha: 0.4,
      );

  unawaited(
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Presets Info',
      barrierColor: Colors.black.withValues(alpha: 0.25),
      transitionDuration: AppMotion.durationOf(context, AppMotion.standard),
      pageBuilder: (dialogContext, anim1, anim2) => const SizedBox.shrink(),
      transitionBuilder: (dialogContext, anim, secondaryAnim, child) {
        final curvedAnim = anim.drive(CurveTween(curve: AppMotion.enter));
        final maxDialogHeight = math.max(
          80.0,
          screenHeight - topSafe - bottomSafe,
        );

        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(dialogContext).pop(),
              ),
            ),
            Positioned(
              top: tooltipTop,
              left: cardLeft,
              width: cardWidth,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1).animate(curvedAnim),
                alignment: Alignment(alignX, alignY),
                child: FadeTransition(
                  opacity: curvedAnim,
                  child: Semantics(
                    liveRegion: true,
                    container: true,
                    child: Material(
                      color: Colors.transparent,
                      child: GestureDetector(
                        onTap: () => Navigator.of(dialogContext).pop(),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight: maxDialogHeight,
                              ),
                              child: SingleChildScrollView(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: isDark
                                          ? const [
                                              Color(0xFF1E2D25),
                                              Color(0xFF121B16),
                                            ]
                                          : const [
                                              Color(0xFF263D36),
                                              Color(0xFF182A24),
                                            ],
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: borderColor,
                                      width: 1.2,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.35,
                                        ),
                                        blurRadius: 18,
                                        spreadRadius: 1,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF81C784)
                                                  .withValues(alpha: 0.2),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: Border.all(
                                                color: const Color(0xFF81C784)
                                                    .withValues(alpha: 0.4),
                                                width: 0.8,
                                              ),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.bolt_rounded,
                                                  size: 11,
                                                  color: Color(0xFF81C784),
                                                ),
                                                SizedBox(width: 2.5),
                                                Text(
                                                  'AUTO-FILL',
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.bold,
                                                    letterSpacing: 0.6,
                                                    color: Color(0xFF81C784),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          const Expanded(
                                            child: Text(
                                              'Quick Presets',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Dismiss',
                                            onPressed: () =>
                                                Navigator.of(dialogContext)
                                                    .pop(),
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(
                                              minWidth: 48,
                                              minHeight: 48,
                                            ),
                                            style: IconButton.styleFrom(
                                              minimumSize: const Size(48, 48),
                                              tapTargetSize:
                                                  MaterialTapTargetSize.padded,
                                              foregroundColor: Colors.white
                                                  .withValues(alpha: 0.8),
                                            ),
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 16,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      const Text(
                                        'Tap any preset card below to instantly set the category, urgency, and issue details.',
                                        style: TextStyle(
                                          color: Color(0xFFD4E3DC),
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.normal,
                                          height: 1.35,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: showAbove ? null : -6.0,
                              bottom: showAbove ? -6.0 : null,
                              left: relativeX - 6.0,
                              child: CustomPaint(
                                size: const Size(12, 7),
                                painter: _TooltipCaretPainter(
                                  color: baseBgColor,
                                  borderColor: borderColor,
                                  isPointingUp: !showAbove,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _TooltipCaretPainter extends CustomPainter {
  const _TooltipCaretPainter({
    required this.color,
    required this.borderColor,
    required this.isPointingUp,
  });

  final Color color;
  final Color borderColor;
  final bool isPointingUp;

  static final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  static final Paint _borderPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  static final Map<(Size, bool), ({Path fill, Path border})> _pathCache =
      <(Size, bool), ({Path fill, Path border})>{};

  static ({Path fill, Path border}) _pathsFor(Size size, bool isPointingUp) {
    final key = (size, isPointingUp);
    final cached = _pathCache[key];
    if (cached != null) return cached;

    final fill = Path();
    final border = Path();
    if (isPointingUp) {
      fill
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..close();
      border
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 0)
        ..lineTo(size.width, size.height);
    } else {
      fill
        ..moveTo(0, 0)
        ..lineTo(size.width / 2, size.height)
        ..lineTo(size.width, 0)
        ..close();
      border
        ..moveTo(0, 0)
        ..lineTo(size.width / 2, size.height)
        ..lineTo(size.width, 0);
    }

    if (_pathCache.length >= 8) {
      _pathCache.remove(_pathCache.keys.first);
    }
    return _pathCache[key] = (fill: fill, border: border);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paths = _pathsFor(size, isPointingUp);
    _fillPaint.color = color;
    _borderPaint.color = borderColor;
    canvas.drawPath(paths.fill, _fillPaint);
    canvas.drawPath(paths.border, _borderPaint);
  }

  @override
  bool shouldRepaint(covariant _TooltipCaretPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.isPointingUp != isPointingUp;
}

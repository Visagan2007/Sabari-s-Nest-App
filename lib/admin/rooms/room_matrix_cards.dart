import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/widgets/app_avatar.dart';
import '../../shared/widgets/bouncing_button.dart';
import 'room_matrix_models.dart';

class RoomMatrixHeader extends StatelessWidget {
  const RoomMatrixHeader({super.key, required this.onSync});

  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Room Matrix',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: palette.ink900,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Live occupancy & bed allocations',
                style: TextStyle(fontSize: 13, color: palette.ink500),
              ),
            ],
          ),
        ),
        BouncingButton(
          onTap: onSync,
          semanticLabel: 'Sync rooms',
          excludeChildSemantics: true,
          child: Tooltip(
            message: 'Sync rooms',
            excludeFromSemantics: true,
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.cardColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: palette.borderCard),
              ),
              child: Icon(
                Icons.sync_rounded,
                color: palette.brand700,
                size: 20,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class RoomOccupancyOverviewCard extends StatelessWidget {
  const RoomOccupancyOverviewCard({super.key, required this.snapshot});

  final RoomMatrixSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final totalCapacity = snapshot.totalCapacity;
    final occupiedBeds = snapshot.occupiedBeds;
    final vacantBeds = snapshot.vacantBeds;
    final totalRooms = snapshot.totalRooms;
    final targetRatio = totalCapacity > 0
        ? (occupiedBeds / totalCapacity).clamp(0.0, 1.0)
        : 0.0;
    final occupancyPercent = (targetRatio * 100).round();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.borderCard),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.2 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Semantics(
                label: 'Hostel occupancy',
                value: '$occupancyPercent%',
                child: ExcludeSemantics(
                  child: SizedBox(
                    width: 58,
                    height: 58,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        TweenAnimationBuilder<double>(
                          tween: Tween<double>(begin: 0.0, end: targetRatio),
                          duration: AppMotion.durationOf(
                            context,
                            AppMotion.standard,
                          ),
                          curve: AppMotion.enter,
                          builder: (context, value, child) => MotionProgress(
                            child: CircularProgressIndicator(
                              value: value,
                              strokeWidth: 6,
                              backgroundColor: palette.borderCard,
                              color: palette.brand700,
                            ),
                          ),
                        ),
                        Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '$occupancyPercent%',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: palette.brand700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hostel Occupancy',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: palette.ink900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$occupiedBeds of $totalCapacity total beds currently occupied',
                      style: TextStyle(fontSize: 12, color: palette.ink500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: palette.surfaceContainer),
          const SizedBox(height: 14),
          Row(
            children: [
              _MiniMetric(
                label: 'Occupied',
                value: '$occupiedBeds Beds',
                color: palette.brand700,
                icon: Icons.bed_rounded,
              ),
              Container(height: 28, width: 1, color: palette.surfaceContainer),
              _MiniMetric(
                label: 'Available',
                value: '$vacantBeds Beds',
                color: palette.statusWarning,
                icon: Icons.event_seat_rounded,
              ),
              Container(height: 28, width: 1, color: palette.surfaceContainer),
              _MiniMetric(
                label: 'Total Rooms',
                value: '$totalRooms Room${totalRooms == 1 ? '' : 's'}',
                color: palette.ink700,
                icon: Icons.apartment_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MotionSwitcher(
                  retainOutgoing: false,
                  child: FittedBox(
                    key: ValueKey(value),
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: palette.ink900,
                      ),
                    ),
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(fontSize: 10, color: palette.ink500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class UnassignedResidentsBanner extends StatelessWidget {
  const UnassignedResidentsBanner({
    super.key,
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final label =
        '$count Registered Resident${count > 1 ? 's' : ''} Awaiting Room';
    return BouncingButton(
      onTap: onTap,
      semanticLabel: '$label, tap to review and allocate beds',
      excludeChildSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: palette.warningBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: palette.statusWarning.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: palette.statusWarning.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.person_add_alt_1_rounded,
                color: palette.statusWarning,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: palette.statusWarning,
                    ),
                  ),
                  Text(
                    'Tap to review and allocate beds',
                    style: TextStyle(fontSize: 11, color: palette.ink500),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: palette.statusWarning),
          ],
        ),
      ),
    );
  }
}

class RoomFilterBar extends StatelessWidget {
  const RoomFilterBar({
    super.key,
    required this.searchController,
    required this.searchQuery,
    required this.floors,
    required this.selectedFloorFilter,
    required this.occupancyFilter,
    required this.onClearSearch,
    required this.onFloorChanged,
    required this.onOccupancyChanged,
  });

  final TextEditingController searchController;
  final String searchQuery;
  final List<FloorDefinition> floors;
  final int? selectedFloorFilter;
  final String occupancyFilter;
  final VoidCallback onClearSearch;
  final ValueChanged<int?> onFloorChanged;
  final ValueChanged<String> onOccupancyChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final validFloorFilter =
        selectedFloorFilter != null &&
            floors.any((f) => f.floorNumber == selectedFloorFilter)
        ? selectedFloorFilter
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.borderCard),
            ),
            child: TextField(
              controller: searchController,
              style: TextStyle(color: palette.ink900, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Search resident, phone, or room (e.g. F1, Sam)...',
                hintStyle: TextStyle(color: palette.ink500, fontSize: 13),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: palette.ink500,
                  size: 20,
                ),
                suffixIcon: searchQuery.isNotEmpty
                    ? MotionPress(
                        child: IconButton(
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          tooltip: 'Clear search',
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: palette.ink500,
                          ),
                          onPressed: onClearSearch,
                        ),
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _FloorDropdown(
                floors: floors,
                selectedFloorFilter: validFloorFilter,
                onChanged: onFloorChanged,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _OccupancyDropdown(
                occupancyFilter: occupancyFilter,
                onChanged: onOccupancyChanged,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _FloorDropdown extends StatelessWidget {
  const _FloorDropdown({
    required this.floors,
    required this.selectedFloorFilter,
    required this.onChanged,
  });

  final List<FloorDefinition> floors;
  final int? selectedFloorFilter;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isFiltered = selectedFloorFilter != null;
    final selectedName = selectedFloorFilter == null
        ? 'All Floors'
        : floors
              .firstWhere(
                (f) => f.floorNumber == selectedFloorFilter,
                orElse: () => FloorDefinition(
                  floorNumber: selectedFloorFilter!,
                  floorName: floorLabelForNumber(selectedFloorFilter!),
                  rooms: const [],
                ),
              )
              .floorName;

    return Semantics(
      label: 'Filter by floor',
      value: selectedName,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: palette.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isFiltered ? palette.brand700 : palette.surfaceContainer,
              width: isFiltered ? 1.5 : 1.0,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<int?>(
              value: selectedFloorFilter,
              isExpanded: true,
              dropdownColor: palette.cardColor,
              borderRadius: BorderRadius.circular(12),
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                color: palette.ink500,
                size: 20,
              ),
              style: TextStyle(
                color: palette.ink900,
                fontSize: 13,
                fontWeight: isFiltered ? FontWeight.bold : FontWeight.w600,
              ),
              items: [
                DropdownMenuItem<int?>(
                  value: null,
                  child: Row(
                    children: [
                      Icon(
                        Icons.layers_rounded,
                        size: 16,
                        color: palette.brand700,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'All Floors',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                ...floors.map(
                  (floor) => DropdownMenuItem<int?>(
                    value: floor.floorNumber,
                    child: Row(
                      children: [
                        Icon(
                          Icons.stairs_rounded,
                          size: 16,
                          color: palette.brand700,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            floor.floorName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              onChanged: onChanged,
            ),
          ),
        ),
      ),
    );
  }
}

class _OccupancyDropdown extends StatelessWidget {
  const _OccupancyDropdown({
    required this.occupancyFilter,
    required this.onChanged,
  });

  final String occupancyFilter;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isFiltered = occupancyFilter != 'all';
    final label = switch (occupancyFilter) {
      'available' => 'Available Beds',
      'full' => 'Full Rooms',
      _ => 'All Rooms',
    };

    return Semantics(
      label: 'Filter by room occupancy',
      value: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: palette.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isFiltered ? palette.brand700 : palette.surfaceContainer,
              width: isFiltered ? 1.5 : 1.0,
            ),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: occupancyFilter,
              isExpanded: true,
              dropdownColor: palette.cardColor,
              borderRadius: BorderRadius.circular(12),
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                color: palette.ink500,
                size: 20,
              ),
              style: TextStyle(
                color: palette.ink900,
                fontSize: 13,
                fontWeight: isFiltered ? FontWeight.bold : FontWeight.w600,
              ),
              items: [
                DropdownMenuItem(
                  value: 'all',
                  child: Row(
                    children: [
                      Icon(
                        Icons.meeting_room_rounded,
                        size: 16,
                        color: palette.brand700,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'All Rooms',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: 'available',
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: palette.brand700,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Available Beds',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: 'full',
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: palette.ink500,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Full Rooms',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              onChanged: (val) {
                if (val != null) onChanged(val);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class FloorHeaderTile extends StatelessWidget {
  const FloorHeaderTile({
    super.key,
    required this.floor,
    required this.snapshot,
  });

  final FloorDefinition floor;
  final RoomMatrixSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    var floorTotalBeds = 0;
    var floorOccupiedBeds = 0;

    for (final room in floor.rooms) {
      floorTotalBeds += room.capacity;
      for (final bed in room.beds) {
        if (snapshot.occupantFor(room.roomNumber, bed.bedNumber) != null) {
          floorOccupiedBeds++;
        }
      }
    }

    final floorPercent = floorTotalBeds > 0
        ? ((floorOccupiedBeds / floorTotalBeds) * 100).round()
        : 0;

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: palette.mint100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.stairs_rounded,
                    color: palette.brand700,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    floor.floorName,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: palette.ink900,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: palette.borderCard),
                ),
                child: Text(
                  '$floorOccupiedBeds / $floorTotalBeds Beds ($floorPercent%)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: palette.ink700,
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

class RoomMatrixCard extends StatelessWidget {
  const RoomMatrixCard({
    super.key,
    required this.room,
    required this.snapshot,
    required this.actionsDisabled,
    required this.onRoomDetailsTap,
    required this.onVacantBedTap,
    required this.onOccupiedBedTap,
  });

  final RoomDefinition room;
  final RoomMatrixSnapshot snapshot;
  final bool actionsDisabled;
  final VoidCallback onRoomDetailsTap;
  final void Function(BedDefinition bed) onVacantBedTap;
  final void Function(BedDefinition bed, Map<String, dynamic> occupant)
  onOccupiedBedTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    var vacantCount = 0;
    for (final bed in room.beds) {
      if (snapshot.occupantFor(room.roomNumber, bed.bedNumber) == null) {
        vacantCount++;
      }
    }
    final capacity = room.capacity;
    final occupiedCount = capacity - vacantCount;
    final isFull = capacity > 0 && vacantCount == 0;
    final fillRatio = capacity > 0
        ? (occupiedCount / capacity).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: palette.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.borderCard),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: palette.isDark ? 0.2 : 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: palette.surfaceContainer.withValues(alpha: 0.8),
                ),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final heading = Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isFull
                            ? palette.surfaceContainer
                            : palette.mint100,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.meeting_room_rounded,
                        color: isFull ? palette.ink500 : palette.brand700,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Room ${room.roomNumber}',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: palette.ink900,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${room.roomType} \u2022 $occupiedCount/$capacity Occupied',
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.ink500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
                final actions = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isFull
                            ? palette.surfaceContainer
                            : palette.mint100,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        isFull ? 'FULL' : '$vacantCount VACANT',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: isFull ? palette.ink500 : palette.brand700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    MotionPress(
                      child: IconButton(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: palette.ink500,
                        ),
                        tooltip: 'Room ${room.roomNumber} details',
                        onPressed: onRoomDetailsTap,
                      ),
                    ),
                  ],
                );
                final compact =
                    constraints.maxWidth < 360 ||
                    MediaQuery.textScalerOf(context).scale(12) > 16;

                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [heading, const SizedBox(height: 8), actions],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: heading),
                    const SizedBox(width: 8),
                    actions,
                  ],
                );
              },
            ),
          ),
          Semantics(
            label: 'Room ${room.roomNumber} occupancy',
            value: '$occupiedCount of $capacity occupied',
            child: ExcludeSemantics(
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.0, end: fillRatio),
                duration: AppMotion.durationOf(context, AppMotion.standard),
                curve: AppMotion.enter,
                builder: (context, value, child) => MotionProgress(
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 3.5,
                    backgroundColor: palette.surfaceContainer.withValues(
                      alpha: 0.3,
                    ),
                    color: isFull ? palette.ink500 : palette.brand700,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final standardColumns = constraints.maxWidth > 550 ? 3 : 2;
                final textScale =
                    MediaQuery.textScalerOf(context).scale(12) / 12;
                final columns = (constraints.maxWidth / (140 * textScale))
                    .floor()
                    .clamp(1, standardColumns);
                final itemWidth =
                    (constraints.maxWidth - (columns - 1) * 10) / columns;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: room.beds
                      .map((bed) {
                        final occupant = snapshot.occupantFor(
                          room.roomNumber,
                          bed.bedNumber,
                        );
                        return ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: itemWidth,
                            maxWidth: itemWidth,
                            minHeight: 92,
                          ),
                          child: _BedTile(
                            roomNumber: room.roomNumber,
                            bed: bed,
                            occupant: occupant,
                            actionsDisabled: actionsDisabled,
                            onVacantTap: () => onVacantBedTap(bed),
                            onOccupiedTap: occupant == null
                                ? null
                                : () => onOccupiedBedTap(bed, occupant),
                          ),
                        );
                      })
                      .toList(growable: false),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _BedTile extends StatelessWidget {
  const _BedTile({
    required this.roomNumber,
    required this.bed,
    required this.occupant,
    required this.actionsDisabled,
    required this.onVacantTap,
    required this.onOccupiedTap,
  });

  final String roomNumber;
  final BedDefinition bed;
  final Map<String, dynamic>? occupant;
  final bool actionsDisabled;
  final VoidCallback onVacantTap;
  final VoidCallback? onOccupiedTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (occupant == null) {
      return BouncingButton(
        onTap: actionsDisabled ? null : onVacantTap,
        semanticLabel:
            'Room $roomNumber, Bed ${bed.bedNumber}, Vacant, tap to assign',
        excludeChildSemantics: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.surfaceContainer),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 74),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Bed ${bed.bedNumber}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: palette.ink500,
                          ),
                        ),
                      ),
                    ),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: palette.statusWarning,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: palette.mint100,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.add, size: 14, color: palette.brand700),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Vacant',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: palette.brand700,
                            ),
                          ),
                          Text(
                            'Tap to assign',
                            style: TextStyle(
                              fontSize: 10,
                              color: palette.ink500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final name = nonEmptyTrimmed(occupant!['name']) ?? 'Resident';
    final avatar = occupant!['avatar_url']?.toString();
    final phone = nonEmptyTrimmed(occupant!['phone']) ?? '';

    return BouncingButton(
      onTap: actionsDisabled ? null : onOccupiedTap,
      semanticLabel:
          'Room $roomNumber, Bed ${bed.bedNumber}, occupied by $name, tap to manage',
      excludeChildSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: palette.mint100.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: palette.brand700.withValues(alpha: 0.3)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 74),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.mint100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Bed ${bed.bedNumber}',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: palette.brand700,
                        ),
                      ),
                    ),
                  ),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: palette.brand700,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  AppAvatar(
                    radius: 14,
                    imageUrl: avatar,
                    name: name,
                    backgroundColor: palette.mint100,
                    foregroundColor: palette.brand700,
                    fontSize: 11,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: palette.ink900,
                          ),
                        ),
                        if (phone.isNotEmpty)
                          Text(
                            phone,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: palette.ink500,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/motion.dart';
import '../../shared/utils/bed_number.dart';
import '../../shared/widgets/app_avatar.dart';
import 'room_matrix_models.dart';

enum ResidentSheetAction { transfer, vacate }

sealed class RoomDetailsAction {
  const RoomDetailsAction();
}

class ManageRoomOccupantAction extends RoomDetailsAction {
  const ManageRoomOccupantAction({
    required this.occupant,
    required this.roomNumber,
    required this.bedNumber,
  });

  final Map<String, dynamic> occupant;
  final String roomNumber;
  final String bedNumber;
}

class AssignRoomBedAction extends RoomDetailsAction {
  const AssignRoomBedAction({
    required this.roomNumber,
    required this.bedIdentifier,
    required this.bedNumber,
  });

  final String roomNumber;
  final String bedIdentifier;
  final String bedNumber;
}

Widget _sheetHandle(AppPalette palette) => Center(
  child: Container(
    width: 44,
    height: 5,
    decoration: BoxDecoration(
      color: palette.ink500.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(10),
    ),
  ),
);

double _sheetMaxHeight(BuildContext context, {double ratio = 0.8}) {
  final size = MediaQuery.sizeOf(context);
  final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
  return math.max(240.0, (size.height - insetBottom) * ratio);
}

Future<Map<String, dynamic>?> showAssignResidentForBedSheet(
  BuildContext context, {
  required String roomNumber,
  required String bedNumber,
  required ValueListenable<RoomMatrixSnapshot> snapshotListenable,
  required ValueListenable<bool> actionsDisabledListenable,
}) {
  var searchFilter = '';
  return showMotionBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (sheetContext, setModalState) {
          return ListenableBuilder(
            listenable: Listenable.merge([
              snapshotListenable,
              actionsDisabledListenable,
            ]),
            builder: (sheetContext, _) {
              final palette = AppPalette.of(sheetContext);
              final onPrimary = Theme.of(sheetContext).colorScheme.onPrimary;
              final snapshot = snapshotListenable.value;
              final disabled = actionsDisabledListenable.value;
              final currentOccupant = snapshot.occupantFor(
                roomNumber,
                bedNumber,
              );
              final unassigned = snapshot.unassignedResidents;
              final filtered = unassigned
                  .where((r) {
                    if (searchFilter.isEmpty) return true;
                    final q = searchFilter.toLowerCase();
                    final name = (r['name'] ?? '').toString().toLowerCase();
                    final phone = (r['phone'] ?? '').toString().toLowerCase();
                    final inst = (r['institution'] ?? '')
                        .toString()
                        .toLowerCase();
                    return name.contains(q) ||
                        phone.contains(q) ||
                        inst.contains(q);
                  })
                  .toList(growable: false);

              final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
              return Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: _sheetMaxHeight(sheetContext, ratio: 0.78),
                  ),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    decoration: BoxDecoration(
                      color: palette.cardColor,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                      border: Border.all(color: palette.borderCard),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sheetHandle(palette),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Assign Resident',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: palette.ink900,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Target: Room $roomNumber \u2022 Bed $bedNumber',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.brand700,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: palette.mint100,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${unassigned.length} waiting',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: palette.brand700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (currentOccupant != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: palette.pink100,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'Bed already occupied by ${currentOccupant['name'] ?? 'a resident'}.',
                              style: TextStyle(
                                color: palette.statusDanger,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        TextField(
                          onChanged: (val) =>
                              setModalState(() => searchFilter = val),
                          style: TextStyle(color: palette.ink900, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: 'Search by student name or phone...',
                            hintStyle: TextStyle(
                              color: palette.ink500,
                              fontSize: 13,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: palette.ink500,
                              size: 20,
                            ),
                            filled: true,
                            fillColor: palette.surface,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: palette.surfaceContainer,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: palette.surfaceContainer,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: palette.brand700,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Flexible(
                          child: filtered.isEmpty
                              ? SingleChildScrollView(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 28,
                                    ),
                                    child: Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.person_search_rounded,
                                            size: 48,
                                            color: palette.ink500.withValues(
                                              alpha: 0.5,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            'No matching unassigned residents',
                                            style: TextStyle(
                                              color: palette.ink500,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    color: palette.surfaceContainer.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                  itemBuilder: (context, index) {
                                    final res = filtered[index];
                                    final resName =
                                        nonEmptyTrimmed(res['name']) ??
                                        'Resident';
                                    final resAvatar = res['avatar_url']
                                        ?.toString();
                                    final phone =
                                        nonEmptyTrimmed(res['phone']) ??
                                        'No phone';
                                    final inst = nonEmptyTrimmed(
                                      res['institution'],
                                    );
                                    final canAssign =
                                        !disabled && currentOccupant == null;

                                    return MotionEntrance(
                                      index: index,
                                      child: ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 4,
                                            ),
                                        leading: AppAvatar(
                                          radius: 20,
                                          imageUrl: resAvatar,
                                          name: resName,
                                          backgroundColor: palette.mint100,
                                          foregroundColor: palette.brand700,
                                          fontSize: 15,
                                        ),
                                        title: Text(
                                          resName,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                            color: palette.ink900,
                                          ),
                                        ),
                                        subtitle: Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                phone,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: palette.ink500,
                                                ),
                                              ),
                                            ),
                                            if (inst != null) ...[
                                              Text(
                                                ' \u2022 ',
                                                style: TextStyle(
                                                  color: palette.ink500,
                                                ),
                                              ),
                                              Flexible(
                                                child: Text(
                                                  inst,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: palette.brand700,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        trailing: MotionPress(
                                          enabled: canAssign,
                                          child: ElevatedButton(
                                            onPressed: canAssign
                                                ? () => Navigator.pop(
                                                    sheetContext,
                                                    res,
                                                  )
                                                : null,
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: palette.brand700,
                                              foregroundColor: onPrimary,
                                              elevation: 0,
                                              minimumSize: const Size(48, 48),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                    vertical: 8,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                            ),
                                            child: const Text(
                                              'Assign',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    },
  );
}

Future<VacantBedSlot?> showAssignBedForResidentSheet(
  BuildContext context, {
  required Map<String, dynamic> resident,
  required ValueListenable<RoomMatrixSnapshot> snapshotListenable,
  required ValueListenable<bool> actionsDisabledListenable,
}) {
  final residentId = (resident['id'] ?? '').toString().trim();
  final residentName = nonEmptyTrimmed(resident['name']) ?? 'Resident';
  var searchFilter = '';

  return showMotionBottomSheet<VacantBedSlot>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return StatefulBuilder(
        builder: (sheetContext, setModalState) {
          return ListenableBuilder(
            listenable: Listenable.merge([
              snapshotListenable,
              actionsDisabledListenable,
            ]),
            builder: (sheetContext, _) {
              final palette = AppPalette.of(sheetContext);
              final onPrimary = Theme.of(sheetContext).colorScheme.onPrimary;
              final snapshot = snapshotListenable.value;
              final disabled = actionsDisabledListenable.value;

              Map<String, dynamic>? liveResident;
              for (final item in snapshot.residents) {
                if ((item['id'] ?? '').toString().trim() == residentId) {
                  liveResident = item;
                  break;
                }
              }
              final assignedRoom = nonEmptyTrimmed(liveResident?['room_no']);
              final assignedBed = nonEmptyTrimmed(liveResident?['bed_no']);
              final alreadyAssigned =
                  assignedRoom != null && assignedBed != null;

              final allVacant = snapshot.allVacantBeds();
              final filtered = allVacant
                  .where((slot) {
                    if (searchFilter.isEmpty) return true;
                    final q = searchFilter.toLowerCase();
                    return slot.roomNumber.toLowerCase().contains(q) ||
                        slot.floorName.toLowerCase().contains(q) ||
                        slot.bedNumber.toLowerCase().contains(q);
                  })
                  .toList(growable: false);

              final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
              return Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: _sheetMaxHeight(sheetContext, ratio: 0.78),
                  ),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    decoration: BoxDecoration(
                      color: palette.cardColor,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                      border: Border.all(color: palette.borderCard),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sheetHandle(palette),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Assign Bed',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                      color: palette.ink900,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Resident: $residentName',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.brand700,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: palette.mint100,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${allVacant.length} vacant',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: palette.brand700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (alreadyAssigned) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: palette.warningBg,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$residentName is already assigned to Room $assignedRoom \u2022 Bed ${normalizedBedNumber(assignedBed)}.',
                              style: TextStyle(
                                color: palette.statusWarning,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        TextField(
                          onChanged: (val) =>
                              setModalState(() => searchFilter = val),
                          style: TextStyle(color: palette.ink900, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: 'Search room or floor (e.g. F1, 1st)...',
                            hintStyle: TextStyle(
                              color: palette.ink500,
                              fontSize: 13,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: palette.ink500,
                              size: 20,
                            ),
                            filled: true,
                            fillColor: palette.surface,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: palette.surfaceContainer,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: palette.surfaceContainer,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: palette.brand700,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Flexible(
                          child: filtered.isEmpty
                              ? SingleChildScrollView(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 28,
                                    ),
                                    child: Center(
                                      child: Text(
                                        allVacant.isEmpty
                                            ? 'No vacant beds available in the hostel.'
                                            : 'No matching vacant beds found.',
                                        style: TextStyle(
                                          color: palette.ink500,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : ListView.separated(
                                  shrinkWrap: true,
                                  itemCount: filtered.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    color: palette.surfaceContainer.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                  itemBuilder: (context, index) {
                                    final item = filtered[index];
                                    final canAssign =
                                        !disabled && !alreadyAssigned;
                                    return MotionEntrance(
                                      index: index,
                                      child: ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 2,
                                            ),
                                        leading: Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: palette.mint100,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.meeting_room_rounded,
                                            color: palette.brand700,
                                            size: 20,
                                          ),
                                        ),
                                        title: Text(
                                          'Room ${item.roomNumber} \u2022 Bed ${item.bedNumber}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                            color: palette.ink900,
                                          ),
                                        ),
                                        subtitle: Text(
                                          '${item.floorName} \u2022 ${item.roomType}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: palette.ink500,
                                          ),
                                        ),
                                        trailing: MotionPress(
                                          enabled: canAssign,
                                          child: ElevatedButton(
                                            onPressed: canAssign
                                                ? () => Navigator.pop(
                                                    sheetContext,
                                                    item,
                                                  )
                                                : null,
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: palette.brand700,
                                              foregroundColor: onPrimary,
                                              elevation: 0,
                                              minimumSize: const Size(48, 48),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 14,
                                                    vertical: 8,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(10),
                                              ),
                                            ),
                                            child: const Text(
                                              'Assign',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    },
  );
}

Future<VacantBedSlot?> showTransferBedSheet(
  BuildContext context, {
  required Map<String, dynamic> occupant,
  required String currentRoom,
  required String currentBed,
  required ValueListenable<RoomMatrixSnapshot> snapshotListenable,
  required ValueListenable<bool> actionsDisabledListenable,
}) {
  final residentId = (occupant['id'] ?? '').toString().trim();
  final residentName = nonEmptyTrimmed(occupant['name']) ?? 'Resident';

  return showMotionBottomSheet<VacantBedSlot>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          snapshotListenable,
          actionsDisabledListenable,
        ]),
        builder: (sheetContext, _) {
          final palette = AppPalette.of(sheetContext);
          final onPrimary = Theme.of(sheetContext).colorScheme.onPrimary;
          final snapshot = snapshotListenable.value;
          final disabled = actionsDisabledListenable.value;
          final vacantBeds = snapshot.allVacantBeds();

          Map<String, dynamic>? liveResident;
          for (final item in snapshot.residents) {
            if ((item['id'] ?? '').toString().trim() == residentId) {
              liveResident = item;
              break;
            }
          }
          final stillAtSource =
              liveResident != null &&
              (nonEmptyTrimmed(liveResident['room_no']) ?? '').toUpperCase() ==
                  currentRoom.trim().toUpperCase() &&
              normalizedBedNumber(
                    nonEmptyTrimmed(liveResident['bed_no']) ?? '',
                  ) ==
                  normalizedBedNumber(currentBed);

          final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: _sheetMaxHeight(sheetContext, ratio: 0.72),
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  border: Border.all(color: palette.borderCard),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sheetHandle(palette),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Transfer Resident',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: palette.ink900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Moving: $residentName (Currently in $currentRoom \u2022 Bed $currentBed)',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.brand700,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: palette.mint100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${vacantBeds.length} vacant',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: palette.brand700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!stillAtSource) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: palette.warningBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          'This resident\'s assignment changed recently. Reopen to transfer.',
                          style: TextStyle(
                            color: palette.statusWarning,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      'SELECT DESTINATION BED',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                        color: palette.ink500,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: vacantBeds.isEmpty
                          ? SingleChildScrollView(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 24,
                                ),
                                child: Center(
                                  child: Text(
                                    'No vacant beds available to transfer.',
                                    style: TextStyle(
                                      color: palette.ink500,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: vacantBeds.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                color: palette.surfaceContainer.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                              itemBuilder: (context, index) {
                                final item = vacantBeds[index];
                                final canSelect = !disabled && stillAtSource;
                                return MotionEntrance(
                                  index: index,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    leading: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: palette.mint100,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        Icons.meeting_room_rounded,
                                        color: palette.brand700,
                                        size: 20,
                                      ),
                                    ),
                                    title: Text(
                                      'Room ${item.roomNumber} \u2022 Bed ${item.bedNumber}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: palette.ink900,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${item.floorName} \u2022 ${item.roomType}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.ink500,
                                      ),
                                    ),
                                    trailing: MotionPress(
                                      enabled: canSelect,
                                      child: ElevatedButton(
                                        onPressed: canSelect
                                            ? () => Navigator.pop(
                                                sheetContext,
                                                item,
                                              )
                                            : null,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: palette.brand700,
                                          foregroundColor: onPrimary,
                                          elevation: 0,
                                          minimumSize: const Size(48, 48),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                        child: const Text(
                                          'Select',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

Future<bool?> showConfirmVacateDialog(
  BuildContext context, {
  required String residentName,
  required String roomNumber,
  required String bedNumber,
}) {
  return showMotionDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final palette = AppPalette.of(dialogContext);
      return AlertDialog(
        backgroundColor: palette.surface0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: palette.statusDanger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.person_remove_rounded,
                color: palette.statusDanger,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Vacate Bed?',
                style: TextStyle(
                  color: palette.ink900,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Text(
            'Remove $residentName from Room $roomNumber \u2022 Bed $bedNumber?\n\nThis will mark the bed as vacant and make it available for another resident.',
            style: TextStyle(color: palette.ink700, fontSize: 14),
          ),
        ),
        actions: [
          MotionPress(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(
                'Cancel',
                style: TextStyle(
                  color: palette.ink500,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          MotionPress(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: palette.statusDanger,
                foregroundColor: palette.isDark
                    ? palette.surface
                    : Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Vacate Bed',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<bool?> showConfirmTransferDialog(
  BuildContext context, {
  required String residentName,
  required String fromRoom,
  required String fromBed,
  required String toRoom,
  required String toBed,
}) {
  return showMotionDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final palette = AppPalette.of(dialogContext);
      final onPrimary = Theme.of(dialogContext).colorScheme.onPrimary;
      return AlertDialog(
        backgroundColor: palette.surface0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Confirm Transfer',
          style: TextStyle(color: palette.ink900, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Text(
            'Transfer $residentName from Room $fromRoom Bed $fromBed to Room $toRoom Bed $toBed?',
            style: TextStyle(color: palette.ink700, fontSize: 14),
          ),
        ),
        actions: [
          MotionPress(
            child: TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text('Cancel', style: TextStyle(color: palette.ink500)),
            ),
          ),
          MotionPress(
            child: ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: palette.brand700,
                foregroundColor: onPrimary,
              ),
              child: const Text('Confirm Transfer'),
            ),
          ),
        ],
      );
    },
  );
}

Future<ResidentSheetAction?> showResidentManagementSheet(
  BuildContext context, {
  required Map<String, dynamic> occupant,
  required String roomNumber,
  required String bedNumber,
  required ValueListenable<RoomMatrixSnapshot> snapshotListenable,
  required ValueListenable<bool> actionsDisabledListenable,
  required void Function(String phone) onCall,
  required void Function(String phone, String name) onWhatsApp,
}) {
  final occupantId = (occupant['id'] ?? '').toString().trim();

  return showMotionBottomSheet<ResidentSheetAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          snapshotListenable,
          actionsDisabledListenable,
        ]),
        builder: (sheetContext, _) {
          final palette = AppPalette.of(sheetContext);
          final snapshot = snapshotListenable.value;
          final disabled = actionsDisabledListenable.value;

          Map<String, dynamic>? liveOccupant;
          if (occupantId.isNotEmpty) {
            for (final item in snapshot.residents) {
              if ((item['id'] ?? '').toString().trim() == occupantId) {
                liveOccupant = item;
                break;
              }
            }
          }
          final active = liveOccupant ?? occupant;
          final liveRoom = nonEmptyTrimmed(active['room_no']);
          final liveBed = nonEmptyTrimmed(active['bed_no']);
          final stillAssigned =
              liveRoom != null &&
              liveBed != null &&
              liveRoom.toUpperCase() == roomNumber.trim().toUpperCase() &&
              normalizedBedNumber(liveBed) == normalizedBedNumber(bedNumber);

          final name = nonEmptyTrimmed(active['name']) ?? 'Resident';
          final avatar = active['avatar_url']?.toString();
          final rawPhone = nonEmptyTrimmed(active['phone']);
          final phoneDisplay = rawPhone ?? 'Not provided';
          final hasCallablePhone =
              rawPhone != null && extractPhoneDigits(rawPhone).isNotEmpty;
          final guardianName = nonEmptyTrimmed(active['guardian_name']);
          final rawGuardianPhone = nonEmptyTrimmed(active['guardian_phone']);
          final hasGuardianPhone =
              rawGuardianPhone != null &&
              extractPhoneDigits(rawGuardianPhone).isNotEmpty;
          final inst = nonEmptyTrimmed(active['institution']);
          final depositPaid = active['deposit_paid'] == true;
          final canMutate = !disabled && stillAssigned;

          final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: _sheetMaxHeight(sheetContext, ratio: 0.85),
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  border: Border.all(color: palette.borderCard),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sheetHandle(palette),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          AppAvatar(
                            radius: 28,
                            imageUrl: avatar,
                            name: name,
                            backgroundColor: palette.mint100,
                            foregroundColor: palette.brand700,
                            fontSize: 22,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: palette.ink900,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: palette.mint100,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'Room $roomNumber \u2022 Bed $bedNumber',
                                        style: TextStyle(
                                          color: palette.brand700,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    if (inst != null)
                                      Text(
                                        inst,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: palette.ink500,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (!stillAssigned) ...[
                        const SizedBox(height: 14),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: palette.warningBg,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            'This resident\'s bed assignment changed. Reopen to manage the updated assignment.',
                            style: TextStyle(
                              color: palette.statusWarning,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: palette.borderCard),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.phone_rounded,
                                  size: 18,
                                  color: palette.ink500,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    phoneDisplay,
                                    style: TextStyle(
                                      color: palette.ink900,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (hasCallablePhone) ...[
                                  MotionPress(
                                    child: IconButton(
                                      constraints: const BoxConstraints(
                                        minWidth: 48,
                                        minHeight: 48,
                                      ),
                                      icon: Icon(
                                        Icons.call,
                                        size: 18,
                                        color: palette.brand700,
                                      ),
                                      onPressed: () => onCall(rawPhone),
                                      tooltip: 'Call $name',
                                    ),
                                  ),
                                  MotionPress(
                                    child: IconButton(
                                      constraints: const BoxConstraints(
                                        minWidth: 48,
                                        minHeight: 48,
                                      ),
                                      icon: Icon(
                                        Icons.chat,
                                        size: 18,
                                        color: palette.brand600,
                                      ),
                                      onPressed: () =>
                                          onWhatsApp(rawPhone, name),
                                      tooltip: 'WhatsApp $name',
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (rawGuardianPhone != null) ...[
                              Divider(
                                color: palette.surfaceContainer,
                                height: 16,
                              ),
                              Row(
                                children: [
                                  Icon(
                                    Icons.family_restroom_rounded,
                                    size: 18,
                                    color: palette.ink500,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Guardian: ${guardianName ?? 'Parent'}',
                                          style: TextStyle(
                                            color: palette.ink900,
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        Text(
                                          rawGuardianPhone,
                                          style: TextStyle(
                                            color: palette.ink500,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (hasGuardianPhone)
                                    MotionPress(
                                      child: IconButton(
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                        icon: Icon(
                                          Icons.call,
                                          size: 18,
                                          color: palette.brand700,
                                        ),
                                        onPressed: () =>
                                            onCall(rawGuardianPhone),
                                        tooltip:
                                            'Call guardian ${guardianName ?? 'Parent'}',
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            Divider(
                              color: palette.surfaceContainer,
                              height: 16,
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    'Security Deposit Status',
                                    style: TextStyle(
                                      color: palette.ink700,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: depositPaid
                                        ? palette.mint100
                                        : palette.warningBg,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    depositPaid ? 'PAID' : 'PENDING',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: depositPaid
                                          ? palette.brand700
                                          : palette.statusWarning,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final transferButton = OutlinedButton.icon(
                            onPressed: canMutate
                                ? () => Navigator.pop(
                                    sheetContext,
                                    ResidentSheetAction.transfer,
                                  )
                                : null,
                            icon: Icon(
                              Icons.swap_horiz_rounded,
                              size: 18,
                              color: canMutate
                                  ? palette.brand700
                                  : palette.ink300,
                            ),
                            label: Text(
                              'Transfer Bed',
                              style: TextStyle(
                                color: canMutate
                                    ? palette.brand700
                                    : palette.ink300,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                color: canMutate
                                    ? palette.brand700
                                    : palette.ink300,
                              ),
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          );
                          final vacateButton = ElevatedButton.icon(
                            onPressed: canMutate
                                ? () => Navigator.pop(
                                    sheetContext,
                                    ResidentSheetAction.vacate,
                                  )
                                : null,
                            icon: const Icon(
                              Icons.person_remove_rounded,
                              size: 18,
                            ),
                            label: const Text(
                              'Vacate Bed',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: palette.statusDanger,
                              foregroundColor: palette.isDark
                                  ? palette.surface
                                  : Colors.white,
                              elevation: 0,
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          );
                          final stack =
                              constraints.maxWidth < 280 ||
                              (constraints.maxWidth < 380 &&
                                  MediaQuery.textScalerOf(context).scale(14) >
                                      18);
                          if (stack) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                transferButton,
                                const SizedBox(height: 10),
                                vacateButton,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: transferButton),
                              const SizedBox(width: 12),
                              Expanded(child: vacateButton),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

Future<RoomDetailsAction?> showRoomDetailsSheet(
  BuildContext context, {
  required String roomNumber,
  required ValueListenable<RoomMatrixSnapshot> snapshotListenable,
  required ValueListenable<bool> actionsDisabledListenable,
}) {
  return showMotionBottomSheet<RoomDetailsAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          snapshotListenable,
          actionsDisabledListenable,
        ]),
        builder: (sheetContext, _) {
          final palette = AppPalette.of(sheetContext);
          final snapshot = snapshotListenable.value;
          final disabled = actionsDisabledListenable.value;
          final room = snapshot.roomByNumber(roomNumber);
          final floor = snapshot.floorForRoom(roomNumber);

          if (room == null) {
            return Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              decoration: BoxDecoration(
                color: palette.cardColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                border: Border.all(color: palette.borderCard),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _sheetHandle(palette),
                  const SizedBox(height: 24),
                  Text(
                    'Room $roomNumber is no longer available.',
                    style: TextStyle(color: palette.ink700),
                  ),
                ],
              ),
            );
          }

          final floorName = floor?.floorName ?? '';
          var vacantCount = 0;
          for (final bed in room.beds) {
            if (snapshot.occupantFor(room.roomNumber, bed.bedNumber) == null) {
              vacantCount++;
            }
          }

          final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: _sheetMaxHeight(sheetContext, ratio: 0.75),
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  border: Border.all(color: palette.borderCard),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sheetHandle(palette),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Room ${room.roomNumber} Overview',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: palette.ink900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${floorName.isNotEmpty ? '$floorName \u2022 ' : ''}${room.roomType} (${room.capacity} Beds)',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.ink500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: vacantCount == 0
                                ? palette.surfaceContainer
                                : palette.mint100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            vacantCount == 0
                                ? 'FULLY OCCUPIED'
                                : '$vacantCount VACANT',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: vacantCount == 0
                                  ? palette.ink500
                                  : palette.brand700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'ROOMMATES & BED ALLOCATION',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                        color: palette.ink500,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: room.beds.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: palette.surfaceContainer.withValues(
                            alpha: 0.5,
                          ),
                        ),
                        itemBuilder: (context, index) {
                          final bed = room.beds[index];
                          final occ = snapshot.occupantFor(
                            room.roomNumber,
                            bed.bedNumber,
                          );

                          if (occ != null) {
                            final name =
                                nonEmptyTrimmed(occ['name']) ?? 'Resident';
                            final phone =
                                nonEmptyTrimmed(occ['phone']) ?? 'No phone';
                            final avatar = occ['avatar_url']?.toString();

                            return MotionEntrance(
                              index: index,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
                                leading: AppAvatar(
                                  radius: 18,
                                  imageUrl: avatar,
                                  name: name,
                                  backgroundColor: palette.mint100,
                                  foregroundColor: palette.brand700,
                                  fontSize: 13,
                                ),
                                title: Row(
                                  children: [
                                    Container(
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
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        name,
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                          color: palette.ink900,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  phone,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: palette.ink500,
                                  ),
                                ),
                                trailing: MotionPress(
                                  child: IconButton(
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    tooltip:
                                        'Manage $name in Bed ${bed.bedNumber}',
                                    icon: Icon(
                                      Icons.more_vert_rounded,
                                      color: palette.ink500,
                                      size: 20,
                                    ),
                                    onPressed: () => Navigator.pop(
                                      sheetContext,
                                      ManageRoomOccupantAction(
                                        occupant: occ,
                                        roomNumber: room.roomNumber,
                                        bedNumber: bed.bedNumber,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }

                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            leading: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: palette.surface,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.single_bed_outlined,
                                color: palette.ink500,
                                size: 18,
                              ),
                            ),
                            title: Row(
                              children: [
                                Container(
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
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Vacant Spot',
                                    style: TextStyle(
                                      color: palette.ink500,
                                      fontSize: 13,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            trailing: TextButton.icon(
                              onPressed: disabled
                                  ? null
                                  : () => Navigator.pop(
                                      sheetContext,
                                      AssignRoomBedAction(
                                        roomNumber: room.roomNumber,
                                        bedIdentifier: bed.rawIdentifier,
                                        bedNumber: bed.bedNumber,
                                      ),
                                    ),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              icon: Icon(
                                Icons.add,
                                size: 14,
                                color: disabled
                                    ? palette.ink300
                                    : palette.brand700,
                              ),
                              label: Text(
                                'Assign',
                                style: TextStyle(
                                  color: disabled
                                      ? palette.ink300
                                      : palette.brand700,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

Future<Map<String, dynamic>?> showUnassignedResidentsSheet(
  BuildContext context, {
  required ValueListenable<RoomMatrixSnapshot> snapshotListenable,
  required ValueListenable<bool> actionsDisabledListenable,
}) {
  return showMotionBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          snapshotListenable,
          actionsDisabledListenable,
        ]),
        builder: (sheetContext, _) {
          final palette = AppPalette.of(sheetContext);
          final onPrimary = Theme.of(sheetContext).colorScheme.onPrimary;
          final snapshot = snapshotListenable.value;
          final disabled = actionsDisabledListenable.value;
          final unassigned = snapshot.unassignedResidents;
          final hasVacantBeds = snapshot.allVacantBeds().isNotEmpty;

          final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
          return Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: _sheetMaxHeight(sheetContext, ratio: 0.78),
              ),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                decoration: BoxDecoration(
                  color: palette.cardColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  border: Border.all(color: palette.borderCard),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _sheetHandle(palette),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Unassigned Residents',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: palette.ink900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${unassigned.length} resident${unassigned.length == 1 ? '' : 's'} awaiting room allocation',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.ink500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: palette.warningBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'ACTION NEEDED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: palette.statusWarning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Flexible(
                      child: unassigned.isEmpty
                          ? SingleChildScrollView(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 28,
                                ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.check_circle_outline_rounded,
                                        size: 48,
                                        color: palette.brand700,
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        'All residents have rooms assigned!',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: palette.ink900,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: unassigned.length,
                              separatorBuilder: (_, _) => Divider(
                                height: 1,
                                color: palette.surfaceContainer.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                              itemBuilder: (context, index) {
                                final res = unassigned[index];
                                final name =
                                    nonEmptyTrimmed(res['name']) ?? 'Resident';
                                final phone =
                                    nonEmptyTrimmed(res['phone']) ?? 'No phone';
                                final avatar = res['avatar_url']?.toString();
                                final inst = nonEmptyTrimmed(
                                  res['institution'],
                                );
                                final canAssign = !disabled;

                                return MotionEntrance(
                                  index: index,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 4,
                                    ),
                                    leading: AppAvatar(
                                      radius: 20,
                                      imageUrl: avatar,
                                      name: name,
                                      backgroundColor: palette.mint100,
                                      foregroundColor: palette.brand700,
                                    ),
                                    title: Text(
                                      name,
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: palette.ink900,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '$phone${inst != null ? ' \u2022 $inst' : ''}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.ink500,
                                      ),
                                    ),
                                    trailing: MotionPress(
                                      enabled: canAssign,
                                      child: ElevatedButton(
                                        onPressed: canAssign
                                            ? () => Navigator.pop(
                                                sheetContext,
                                                hasVacantBeds
                                                    ? res
                                                    : const <String, dynamic>{
                                                        '_no_vacant_beds': true,
                                                      },
                                              )
                                            : null,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: palette.brand700,
                                          foregroundColor: onPrimary,
                                          elevation: 0,
                                          minimumSize: const Size(48, 48),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 8,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                        ),
                                        child: const Text(
                                          'Assign Room',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

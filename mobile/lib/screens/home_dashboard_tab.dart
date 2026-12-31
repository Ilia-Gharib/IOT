import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/device_catalog.dart';
import '../models/smart_device.dart';
import '../services/device_state_controller.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';
import '../widgets/ava/index.dart';
import 'devices/device_detail_router.dart';

/// Complete AVA Home Dashboard Tab:
/// - Sticky glass header (`AvaHeader`)
/// - Category filter chips (`CategoryFilterBar`)
/// - Compact Notification / Telemetry Bar
/// - Scenarios Carousel (`6` exact scenes)
/// - Room Switcher Pills + `⋯` management sheet + `+ اتاق جدید`
/// - 6-column Bento Grid matching Stitch proportions (`4+2`, `2+2+2`, `6`, `3+3`)
/// - Instant Apple Split Hit-Zone toggle + Drag-to-Reorder persisted locally
class HomeDashboardTab extends StatefulWidget {
  final int floor;
  final VoidCallback onOpenProfile;
  final DeviceStateController? controller;

  const HomeDashboardTab({
    super.key,
    required this.floor,
    required this.onOpenProfile,
    this.controller,
  });

  @override
  State<HomeDashboardTab> createState() => _HomeDashboardTabState();
}

class _HomeDashboardTabState extends State<HomeDashboardTab> {
  DeviceStateController? _ownedController;
  DeviceStateController get _ctrl => widget.controller ?? _ownedController!;

  List<SmartRoom> get _rooms => _ctrl.rooms;
  List<SmartDevice> get _devices => _ctrl.devices;
  List<SceneItem> get _scenes => _ctrl.scenes;

  String _activeRoomId = DeviceCatalog.initialRooms.first.id;
  DeviceCategory _selectedCategory = DeviceCategory.all;
  bool _isEditMode = false;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = DeviceStateController()..loadPersisted();
    }
    _ctrl.addListener(_onStateChanged);
    _ensureActiveRoomValid();
  }

  @override
  void didUpdateWidget(covariant HomeDashboardTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      (oldWidget.controller ?? _ownedController)
          ?.removeListener(_onStateChanged);
      _ctrl.addListener(_onStateChanged);
      _ensureActiveRoomValid();
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onStateChanged);
    _ownedController?.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    _ensureActiveRoomValid();
    setState(() {});
  }

  void _ensureActiveRoomValid() {
    if (_rooms.isNotEmpty && !_rooms.any((r) => r.id == _activeRoomId)) {
      _activeRoomId = _rooms.first.id;
    }
  }

  void _toggleDevice(SmartDevice device) {
    _ctrl.toggleDevice(device);
  }

  void _updateDevice(SmartDevice updated) {
    _ctrl.updateDevice(updated);
  }

  void _toggleScene(SceneItem scene) {
    HapticFeedback.lightImpact();
    _ctrl.toggleScene(scene);
  }

  List<SmartDevice> get _visibleDevices {
    final filtered = _selectedCategory == DeviceCategory.all
        ? _devices.where((d) => d.roomId == _activeRoomId).toList()
        : _devices.where((d) => d.category == _selectedCategory).toList();
    filtered.sort((a, b) => a.order.compareTo(b.order));
    return filtered;
  }

  void _reorderRoomDevice(int oldIndex, int newIndex) {
    final list = _visibleDevices;
    if (oldIndex < 0 || oldIndex >= list.length) return;
    final target = newIndex.clamp(0, list.length - 1);
    if (oldIndex == target) return;

    final moved = list.removeAt(oldIndex);
    list.insert(target, moved);

    HapticFeedback.selectionClick();
    _ctrl.reorderRoomDevices(list);
  }

  void _openAddRoomSheet() {
    AvaBottomSheet.show<void>(
      context: context,
      title: 'افزودن اتاق جدید',
      subtitle: 'نام و آیکون اتاق را انتخاب کنید',
      builder: (ctx) => _RoomEditorSheet(
        onSave: (name, iconId) {
          final room = _ctrl.addRoom(name, iconId);
          setState(() {
            _activeRoomId = room.id;
            _selectedCategory = DeviceCategory.all;
          });
          Navigator.of(ctx).pop();
        },
      ),
    );
  }

  void _openRoomManagementSheet() {
    AvaBottomSheet.show<void>(
      context: context,
      title: 'مدیریت اتاق‌ها',
      subtitle: 'ویرایش نام، جابه‌جایی ترتیب یا حذف اتاق',
      builder: (ctx) => _RoomManagementSheet(
        rooms: _rooms,
        onReorder: (oldIdx, newIdx) => _ctrl.reorderRooms(oldIdx, newIdx),
        onRename: (room) {
          Navigator.of(ctx).pop();
          AvaBottomSheet.show<void>(
            context: context,
            title: 'ویرایش اتاق',
            builder: (editCtx) => _RoomEditorSheet(
              initialName: room.name,
              initialIconId: room.iconId,
              onSave: (name, iconId) {
                _ctrl.renameRoom(room.id, name, iconId);
                Navigator.of(editCtx).pop();
              },
            ),
          );
        },
        onDelete: (room) {
          if (_rooms.length <= 1) return;
          _ctrl.deleteRoom(room.id);
          Navigator.of(ctx).pop();
        },
        onAddNew: () {
          Navigator.of(ctx).pop();
          _openAddRoomSheet();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeCount = _devices.where((d) => d.isOn && !d.isDisconnected).length;
    final disconnectedCount = _devices.where((d) => d.isDisconnected).length;
    final visible = _visibleDevices;

    final SmartRoom activeRoom = _rooms.firstWhere(
      (r) => r.id == _activeRoomId,
      orElse: () => _rooms.first,
    );

    return Column(
      children: [
        AvaHeader(
          houseTitle: 'خانه هوشمند آوا',
          floor: widget.floor,
          onOpenProfile: widget.onOpenProfile,
          onAddTap: _openAddRoomSheet,
          isEditMode: _isEditMode,
          onToggleEditMode: () {
            HapticFeedback.lightImpact();
            setState(() => _isEditMode = !_isEditMode);
          },
        ),
        Expanded(
          child: RepaintBoundary(
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
            slivers: [
              // Category filter chips
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 12),
                  child: CategoryFilterBar(
                    selected: _selectedCategory,
                    onSelect: (cat) => setState(() => _selectedCategory = cat),
                  ),
                ),
              ),

              // Compact Notification / Telemetry Bar
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _NotificationSummaryBar(
                    activeDevices: activeCount,
                    totalDevices: _devices.length,
                    disconnectedDevices: disconnectedCount,
                    temperatureLabel: '۲۳.۵°C',
                    humidityLabel: '۴۶٪',
                  ),
                ),
              ),

              // Scenarios Carousel
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 18, 16, 10),
                      child: Row(
                        children: [
                          Text(
                            'سناریوها',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AvaColors.textPrimary,
                            ),
                          ),
                          SizedBox(width: 6),
                          Text(
                            '۶',
                            style: TextStyle(
                              fontFamily: AvaTheme.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AvaColors.textMuted,
                              fontFeatures: AvaTheme.tabularNumbers,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 80,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: _scenes.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 10),
                        itemBuilder: (_, idx) {
                          final scene = _scenes[idx];
                          return _ScenePillCard(
                            scene: scene,
                            onTap: () => _toggleScene(scene),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // Room Switcher Pills + Manage Button
              if (_selectedCategory == DeviceCategory.all)
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      activeRoom.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: AvaTheme.fontFamily,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: AvaColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${visible.length} دستگاه',
                                    style: const TextStyle(
                                      fontFamily: AvaTheme.fontFamily,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: AvaColors.textMuted,
                                      fontFeatures: AvaTheme.tabularNumbers,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: _openRoomManagementSheet,
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: AvaColors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AvaColors.border),
                                ),
                                child: const Icon(
                                  Icons.more_horiz_rounded,
                                  size: 18,
                                  color: AvaColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: _rooms.length + 1,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (_, idx) {
                            if (idx == _rooms.length) {
                              return GestureDetector(
                                onTap: _openAddRoomSheet,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AvaColors.surface,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: AvaColors.orangeBorder,
                                    ),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.add_rounded,
                                        size: 15,
                                        color: AvaColors.orange,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'اتاق جدید',
                                        style: TextStyle(
                                          fontFamily: AvaTheme.fontFamily,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: AvaColors.orange,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }
                            final room = _rooms[idx];
                            final active = room.id == _activeRoomId;
                            return GestureDetector(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _activeRoomId = room.id;
                                  _isEditMode = false;
                                });
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? AvaColors.surfaceElevated
                                      : AvaColors.surface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: active
                                        ? AvaColors.orange
                                        : AvaColors.border,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      DeviceCatalog.iconForRoom(room.iconId),
                                      size: 14,
                                      color: active
                                          ? AvaColors.orange
                                          : AvaColors.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      room.name,
                                      style: TextStyle(
                                        fontFamily: AvaTheme.fontFamily,
                                        fontSize: 11.5,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: active
                                            ? AvaColors.textPrimary
                                            : AvaColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),

              // Bento Grid Hint in Edit Mode
              if (_isEditMode)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Text(
                      'حالت چیدمان فعال است — کارت‌ها را جابه‌جا کنید و در پایان تیک بالا را بزنید.',
                      style: TextStyle(
                        fontFamily: AvaTheme.fontFamily,
                        fontSize: 11.5,
                        color: AvaColors.orange,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),

              // 6-Column Responsive Bento Grid
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 104),
                sliver: SliverToBoxAdapter(
                  child: visible.isEmpty
                      ? _EmptyRoomState(onAddDeviceHint: _openAddRoomSheet)
                      : _isEditMode
                          ? _buildEditableReorderList(visible)
                          : _buildSixColumnBentoGrid(visible),
                ),
              ),
            ],
          ),
        ),
        ),
      ],
    );
  }

  /// Packs devices into exact Stitch 6-column rows (`4+2`, `2+2+2`, `6`, `3+3`).
  Widget _buildSixColumnBentoGrid(List<SmartDevice> devices) {
    final List<List<SmartDevice>> rows = [];
    List<SmartDevice> currentRow = [];
    int usedCols = 0;

    for (final d in devices) {
      final int spanCols = d.gridCols.clamp(2, 6);
      if (usedCols + spanCols > 6 && currentRow.isNotEmpty) {
        rows.add(currentRow);
        currentRow = [];
        usedCols = 0;
      }
      currentRow.add(d);
      usedCols += spanCols;
      if (usedCols >= 6) {
        rows.add(currentRow);
        currentRow = [];
        usedCols = 0;
      }
    }
    if (currentRow.isNotEmpty) {
      rows.add(currentRow);
    }

    return Column(
      children: [
        for (int r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 12),
          Row(
            children: _buildRowChildren(rows[r]),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildRowChildren(List<SmartDevice> rowDevices) {
    final List<Widget> children = [];
    for (int i = 0; i < rowDevices.length; i++) {
      final d = rowDevices[i];
      if (i > 0) children.add(const SizedBox(width: 12));
      children.add(
        Expanded(
          flex: d.gridCols.clamp(2, 6),
          child: GestureDetector(
            onLongPress: () {
              HapticFeedback.mediumImpact();
              setState(() => _isEditMode = true);
            },
            child: BentoDeviceCard.fromDevice(
              device: d,
              height: d.gridCols >= 4 ? 116 : 128,
              onToggle: () => _toggleDevice(d),
              onOpenDetails: () => DeviceDetailRouter.open(
                context,
                device: d,
                onUpdate: _updateDevice,
                controller: _ctrl,
              ),
            ),
          ),
        ),
      );
    }
    return children;
  }

  Widget _buildEditableReorderList(List<SmartDevice> devices) {
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: devices.length,
      onReorder: _reorderRoomDevice,
      proxyDecorator: (child, _, animation) => Material(
        color: Colors.transparent,
        child: ScaleTransition(
          scale: Tween<double>(begin: 1.0, end: 1.03).animate(animation),
          child: child,
        ),
      ),
      itemBuilder: (context, index) {
        final d = devices[index];
        return Padding(
          key: ValueKey(d.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AvaColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AvaColors.orangeBorder),
            ),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: index,
                  child: const Padding(
                    padding: EdgeInsets.only(left: 10),
                    child: Icon(
                      Icons.drag_indicator_rounded,
                      color: AvaColors.orange,
                    ),
                  ),
                ),
                AvaIconBox(
                  iconKey: d.iconKey,
                  isOn: d.isOn,
                  size: 40,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.name,
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AvaColors.textPrimary,
                        ),
                      ),
                      Text(
                        d.subtitle,
                        style: const TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 11.5,
                          color: AvaColors.textSecondary,
                          fontFeatures: AvaTheme.tabularNumbers,
                        ),
                      ),
                    ],
                  ),
                ),
                _SizeCycleButton(
                  gridCols: d.gridCols,
                  onTap: () {
                    final nextCols = d.gridCols == 2
                        ? 3
                        : (d.gridCols == 3 ? 4 : (d.gridCols == 4 ? 6 : 2));
                    _updateDevice(
                      d.copyWith(
                        gridCols: nextCols,
                        span: nextCols >= 4
                            ? DeviceSpan.twoByOne
                            : DeviceSpan.oneByOne,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SizeCycleButton extends StatelessWidget {
  final int gridCols;
  final VoidCallback onTap;

  const _SizeCycleButton({required this.gridCols, required this.onTap});

  String get _label {
    switch (gridCols) {
      case 2:
        return '۱/۳';
      case 3:
        return '۱/۲';
      case 4:
        return '۲/۳';
      default:
        return 'کامل';
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AvaColors.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AvaColors.border),
        ),
        child: Text(
          _label,
          style: const TextStyle(
            fontFamily: AvaTheme.fontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: AvaColors.orange,
            fontFeatures: AvaTheme.tabularNumbers,
          ),
        ),
      ),
    );
  }
}

class _NotificationSummaryBar extends StatelessWidget {
  final int activeDevices;
  final int totalDevices;
  final int disconnectedDevices;
  final String temperatureLabel;
  final String humidityLabel;

  const _NotificationSummaryBar({
    required this.activeDevices,
    required this.totalDevices,
    required this.disconnectedDevices,
    required this.temperatureLabel,
    required this.humidityLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: Row(
        children: [
          _MetricChip(
            icon: Icons.power_settings_new_rounded,
            color: AvaColors.orange,
            label: '$activeDevices از $totalDevices فعال',
          ),
          const _BarDivider(),
          _MetricChip(
            icon: Icons.thermostat_rounded,
            color: AvaColors.cyan,
            label: temperatureLabel,
          ),
          const _BarDivider(),
          _MetricChip(
            icon: Icons.water_drop_outlined,
            color: AvaColors.green,
            label: humidityLabel,
          ),
          if (disconnectedDevices > 0) ...[
            const _BarDivider(),
            _MetricChip(
              icon: Icons.link_off_rounded,
              color: AvaColors.red,
              label: '$disconnectedDevices قطع',
            ),
          ],
        ],
      ),
    );
  }
}

class _BarDivider extends StatelessWidget {
  const _BarDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: AvaColors.border,
    );
  }
}

class _MetricChip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;

  const _MetricChip({
    required this.icon,
    required this.color,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AvaColors.textPrimary,
                fontFeatures: AvaTheme.tabularNumbers,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScenePillCard extends StatelessWidget {
  final SceneItem scene;
  final VoidCallback onTap;

  const _ScenePillCard({
    required this.scene,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool active = scene.isOn;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: 154,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: active ? AvaColors.glassSceneActive : AvaColors.glassScene,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active
                ? AvaColors.orange.withValues(alpha: 0.75)
                : AvaColors.borderSubtle,
            width: 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: active ? AvaColors.orangeSoft : AvaColors.surface,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: active ? AvaColors.orangeBorder : AvaColors.border,
                ),
              ),
              child: Icon(
                DeviceCatalog.iconForScene(scene.iconId),
                size: 18,
                color: active ? AvaColors.orange : AvaColors.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scene.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AvaColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    scene.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color:
                          active ? AvaColors.orange : AvaColors.textSecondary,
                      fontFeatures: AvaTheme.tabularNumbers,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyRoomState extends StatelessWidget {
  final VoidCallback onAddDeviceHint;

  const _EmptyRoomState({required this.onAddDeviceHint});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 20),
      decoration: BoxDecoration(
        color: AvaColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AvaColors.borderSubtle),
      ),
      child: const Column(
        children: [
          Icon(
            Icons.dashboard_customize_outlined,
            size: 38,
            color: AvaColors.textMuted,
          ),
          SizedBox(height: 10),
          Text(
            'هنوز دستگاهی در این بخش قرار ندارد',
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AvaColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _RoomEditorSheet extends StatefulWidget {
  final String initialName;
  final String initialIconId;
  final void Function(String name, String iconId) onSave;

  const _RoomEditorSheet({
    this.initialName = '',
    this.initialIconId = 'sofa',
    required this.onSave,
  });

  @override
  State<_RoomEditorSheet> createState() => _RoomEditorSheetState();
}

class _RoomEditorSheetState extends State<_RoomEditorSheet> {
  late final TextEditingController _nameCtrl;
  late String _iconId;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _iconId = widget.initialIconId;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _nameCtrl,
            style: const TextStyle(
              fontFamily: AvaTheme.fontFamily,
              color: AvaColors.textPrimary,
            ),
            decoration: InputDecoration(
              labelText: 'نام اتاق',
              hintText: 'مثلاً اتاق کار یا تراس',
              labelStyle: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                color: AvaColors.textSecondary,
              ),
              filled: true,
              fillColor: AvaColors.surfaceDim,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AvaColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AvaColors.orange),
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'آیکون اتاق',
            style: TextStyle(
              fontFamily: AvaTheme.fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AvaColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: DeviceCatalog.roomIconOptions.map((opt) {
              final active = opt.id == _iconId;
              return GestureDetector(
                onTap: () => setState(() => _iconId = opt.id),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? AvaColors.orangeSoft : AvaColors.surfaceDim,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active ? AvaColors.orange : AvaColors.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        opt.icon,
                        size: 16,
                        color: active
                            ? AvaColors.orange
                            : AvaColors.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        opt.label,
                        style: TextStyle(
                          fontFamily: AvaTheme.fontFamily,
                          fontSize: 11.5,
                          color: active
                              ? AvaColors.orange
                              : AvaColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          ElevatedButton(
            onPressed: () {
              final name = _nameCtrl.text.trim();
              if (name.isEmpty) return;
              widget.onSave(name, _iconId);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AvaColors.orange,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontFamily: AvaTheme.fontFamily,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('ذخیره اتاق'),
          ),
        ],
      ),
    );
  }
}

class _RoomManagementSheet extends StatelessWidget {
  final List<SmartRoom> rooms;
  final void Function(int oldIdx, int newIdx) onReorder;
  final ValueChanged<SmartRoom> onRename;
  final ValueChanged<SmartRoom> onDelete;
  final VoidCallback onAddNew;

  const _RoomManagementSheet({
    required this.rooms,
    required this.onReorder,
    required this.onRename,
    required this.onDelete,
    required this.onAddNew,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: ReorderableListView.builder(
              shrinkWrap: true,
              itemCount: rooms.length,
              onReorder: onReorder,
              itemBuilder: (_, idx) {
                final room = rooms[idx];
                return ListTile(
                  key: ValueKey(room.id),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AvaColors.surfaceDim,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AvaColors.border),
                    ),
                    child: Icon(
                      DeviceCatalog.iconForRoom(room.iconId),
                      size: 18,
                      color: AvaColors.orange,
                    ),
                  ),
                  title: Text(
                    room.name,
                    style: const TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AvaColors.textPrimary,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        color: AvaColors.textSecondary,
                        onPressed: () => onRename(room),
                      ),
                      if (rooms.length > 1)
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          color: AvaColors.red,
                          onPressed: () => onDelete(room),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onAddNew,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('افزودن اتاق جدید'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AvaColors.orange,
                side: const BorderSide(color: AvaColors.orangeBorder),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontFamily: AvaTheme.fontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

import React, { useMemo, useRef, useState } from 'react';
import {
  Plus,
  User,
  ChevronLeft,
  ArrowRight,
  Power,
  MoreHorizontal,
  Check,
  SlidersHorizontal,
  LayoutGrid,
  Lightbulb,
  Thermometer,
  Shield,
  Activity,
  Music,
  Utensils,
  Watch,
  Sun,
  Film,
  DoorClosed,
  Moon,
  Sparkles,
  Briefcase,
  GripVertical,
  ArrowUp,
  ArrowDown,
} from 'lucide-react';
import {
  CATEGORY_CHIPS,
  INITIAL_AUTOMATIONS,
  INITIAL_DEVICES,
  INITIAL_ROOMS,
  INITIAL_SCENES,
  INITIAL_SLEEP_SYNC,
} from './data/mockData';
import {
  AppLockConfig,
  AutomationItem,
  CardSpan,
  CategoryIconId,
  DeviceCategory,
  DeviceItem,
  RoomIconId,
  RoomItem,
  SceneIconId,
  SceneItem,
  SleepSyncConfig,
} from './types/ava';
import { RoomIcon } from './components/RoomIcon';
import { DraggableBentoGrid } from './components/DraggableBentoGrid';
import { RoomSettingsSheet } from './components/RoomSettingsSheet';
import { BottomNav, NavTab } from './components/BottomNav';
import { BottomSheet } from './components/ui/BottomSheet';
import { AutomationScreen } from './components/AutomationScreen';
import { AvaLiveOverlay } from './components/AvaLiveOverlay';
import { SettingsScreen } from './components/SettingsScreen';
import { AppLockOverlay } from './components/AppLockOverlay';
import { DeviceDetailScreen } from './components/DeviceDetailScreen';

const SPAN_CYCLE: CardSpan[] = ['2x1', '3x1', '4x1', '2x2'];

const CategoryIcon: React.FC<{ id: CategoryIconId; className?: string }> = ({
  id,
  className = 'h-4 w-4',
}) => {
  switch (id) {
    case 'grid':
      return <LayoutGrid className={className} />;
    case 'lightbulb':
      return <Lightbulb className={className} />;
    case 'thermometer':
      return <Thermometer className={className} />;
    case 'shield':
      return <Shield className={className} />;
    case 'activity':
      return <Activity className={className} />;
    case 'music':
      return <Music className={className} />;
    case 'utensils':
      return <Utensils className={className} />;
    case 'watch':
      return <Watch className={className} />;
  }
};

const SceneIcon: React.FC<{ id: SceneIconId; className?: string }> = ({
  id,
  className = 'h-[18px] w-[18px]',
}) => {
  switch (id) {
    case 'sun':
      return <Sun className={className} />;
    case 'film':
      return <Film className={className} />;
    case 'door':
      return <DoorClosed className={className} />;
    case 'moon':
      return <Moon className={className} />;
    case 'sparkles':
      return <Sparkles className={className} />;
    case 'briefcase':
      return <Briefcase className={className} />;
  }
};

export const App: React.FC = () => {
  const [rooms, setRooms] = useState<RoomItem[]>(INITIAL_ROOMS);
  const [devices, setDevices] = useState<DeviceItem[]>(INITIAL_DEVICES);
  const [scenes, setScenes] = useState<SceneItem[]>(INITIAL_SCENES);
  const [automations, setAutomations] =
    useState<AutomationItem[]>(INITIAL_AUTOMATIONS);
  const [sleepSync, setSleepSync] =
    useState<SleepSyncConfig>(INITIAL_SLEEP_SYNC);
  const [activeCategory, setActiveCategory] = useState<DeviceCategory>('all');
  const [activeTab, setActiveTab] = useState<NavTab>('home');
  const [editMode, setEditMode] = useState(false);

  // AVA Live full-screen voice overlay
  const [avaLiveOpen, setAvaLiveOpen] = useState(false);

  // Settings & Profile screen + Mandatory App Lock state
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [appLock, setAppLock] = useState<AppLockConfig>({
    isLocked: false,
    pin: '1234',
    biometricEnabled: true,
    autoLockDelay: '1m',
  });
  const [micSensitivity, setMicSensitivity] = useState(72);
  const [voiceCalibrated, setVoiceCalibrated] = useState(true);
  const [securityAlertsEnabled, setSecurityAlertsEnabled] = useState(true);
  const [backupSyncEnabled, setBackupSyncEnabled] = useState(true);

  // Automation editor sheet
  const [autoEditor, setAutoEditor] = useState<{
    open: boolean;
    id: string | null;
  }>({ open: false, id: null });

  // Room Drag-to-Reorder (Pointer Events)
  const [draggingRoomId, setDraggingRoomId] = useState<string | null>(null);
  const [roomDragOffsetY, setRoomDragOffsetY] = useState(0);
  const roomDragOriginY = useRef(0);
  const roomRefs = useRef<Record<string, HTMLElement | null>>({});

  // Room detail & device detail navigation
  const [selectedRoomId, setSelectedRoomId] = useState<string | null>(null);
  const [selectedDeviceId, setSelectedDeviceId] = useState<string | null>(null);

  // Quick "+" menu
  const [plusMenuOpen, setPlusMenuOpen] = useState(false);

  // Room settings / create sheet
  const [roomSheet, setRoomSheet] = useState<{
    open: boolean;
    mode: 'create' | 'edit';
    room: RoomItem | null;
  }>({ open: false, mode: 'create', room: null });

  // Lightweight info sheet
  const [infoSheet, setInfoSheet] = useState<{
    open: boolean;
    title: string;
    subtitle: string;
  }>({ open: false, title: '', subtitle: '' });

  // Long-press timer for dashboard room header (400ms)
  const longPressTimer = useRef<number | null>(null);

  const selectedRoom = useMemo(
    () => rooms.find((r) => r.id === selectedRoomId) ?? null,
    [rooms, selectedRoomId]
  );

  const selectedDevice = useMemo(
    () => devices.find((d) => d.id === selectedDeviceId) ?? null,
    [devices, selectedDeviceId]
  );

  const updateDevice = (id: string, patch: Partial<DeviceItem>) => {
    setDevices((prev) =>
      prev.map((d) => (d.id === id ? { ...d, ...patch } : d))
    );
  };

  const visibleRooms = useMemo(
    () => [...rooms].sort((a, b) => a.order - b.order),
    [rooms]
  );

  const getRoomDevices = (roomId: string) => {
    return devices
      .filter((d) => d.roomId === roomId)
      .filter((d) =>
        activeCategory === 'all' ? true : d.category === activeCategory
      )
      .sort((a, b) => a.order - b.order);
  };

  const handleAvaCommand = (
    cmd: string
  ): { reply: string; action?: string } => {
    const lower = cmd.toLowerCase();
    if (
      lower.includes('چراغ') ||
      lower.includes('روشنایی') ||
      lower.includes('light')
    ) {
      setDevices((prev) =>
        prev.map((d) =>
          d.roomId === 'living-room' && d.category === 'lighting'
            ? { ...d, isOn: true, subtitle: 'روشن · ۷۵٪' }
            : d
        )
      );
      return {
        reply: 'چراغ‌های پذیرایی روشن شد.',
        action: '✓ چراغ‌های پذیرایی روشن شدند',
      };
    }
    if (
      lower.includes('۲۲') ||
      lower.includes('22') ||
      lower.includes('کولر') ||
      lower.includes('دما') ||
      lower.includes('ac')
    ) {
      setDevices((prev) =>
        prev.map((d) =>
          d.category === 'climate'
            ? { ...d, isOn: true, subtitle: 'روشن · ۲۲°', valueBadge: '22°' }
            : d
        )
      );
      return {
        reply: 'اسپلیت پذیرایی روی دمای ۲۲ درجه تنظیم شد.',
        action: '✓ دمای پذیرایی → ۲۲°C',
      };
    }
    if (lower.includes('شب') || lower.includes('night')) {
      setScenes((prev) =>
        prev.map((s) => (s.id === 'sc-night' ? { ...s, isOn: true } : s))
      );
      return {
        reply: 'سناریوی شب بخیر فعال شد.',
        action: '✓ سناریوی شب بخیر فعال شد',
      };
    }
    return {
      reply: 'انجام شد! وضعیت خانه هوشمند شما به‌روزرسانی شد.',
    };
  };

  const toggleScene = (sceneId: string) => {
    setScenes((prev) =>
      prev.map((s) => (s.id === sceneId ? { ...s, isOn: !s.isOn } : s))
    );
  };

  const toggleDevice = (id: string) => {
    setDevices((prev) =>
      prev.map((d) => {
        if (d.id !== id || d.mode !== 'switchable' || d.disconnected) return d;
        const nextOn = !d.isOn;
        return {
          ...d,
          isOn: nextOn,
          subtitle: nextOn ? 'روشن' : 'خاموش',
        };
      })
    );
  };

  const toggleRoomPower = (roomId: string) => {
    setDevices((prev) => {
      const switchables = prev.filter(
        (d) => d.roomId === roomId && d.mode === 'switchable' && !d.disconnected
      );
      const anyOn = switchables.some((d) => d.isOn);
      const nextState = !anyOn;
      return prev.map((d) => {
        if (d.roomId !== roomId || d.mode !== 'switchable' || d.disconnected) {
          return d;
        }
        return {
          ...d,
          isOn: nextState,
          subtitle: nextState ? 'روشن' : 'خاموش',
        };
      });
    });
  };

  const isRoomAnyOn = (roomId: string) =>
    devices.some(
      (d) =>
        d.roomId === roomId &&
        d.mode === 'switchable' &&
        !d.disconnected &&
        d.isOn
    );

  const reorderRoomDevices = (roomId: string, orderedIds: string[]) => {
    setDevices((prev) =>
      prev.map((d) => {
        if (d.roomId !== roomId) return d;
        const idx = orderedIds.indexOf(d.id);
        return idx === -1 ? d : { ...d, order: idx };
      })
    );
  };

  const moveRoomStep = (roomId: string, delta: -1 | 1) => {
    setRooms((prev) => {
      const sorted = [...prev].sort((a, b) => a.order - b.order);
      const fromIdx = sorted.findIndex((r) => r.id === roomId);
      const toIdx = fromIdx + delta;
      if (fromIdx === -1 || toIdx < 0 || toIdx >= sorted.length) return prev;
      const [moved] = sorted.splice(fromIdx, 1);
      sorted.splice(toIdx, 0, moved);
      return sorted.map((r, idx) => ({ ...r, order: idx }));
    });
  };

  const handleRoomDragStart = (
    e: React.PointerEvent<HTMLButtonElement>,
    roomId: string
  ) => {
    if (!editMode) return;
    e.stopPropagation();
    e.currentTarget.setPointerCapture(e.pointerId);
    roomDragOriginY.current = e.clientY;
    setRoomDragOffsetY(0);
    setDraggingRoomId(roomId);
  };

  const handleRoomDragMove = (
    e: React.PointerEvent<HTMLButtonElement>,
    roomId: string
  ) => {
    if (!editMode || draggingRoomId !== roomId) return;
    e.stopPropagation();
    const dy = e.clientY - roomDragOriginY.current;
    setRoomDragOffsetY(dy);

    // Hit-test vertical center against sibling rooms
    for (const candidate of visibleRooms) {
      if (candidate.id === roomId) continue;
      const el = roomRefs.current[candidate.id];
      if (!el) continue;
      const rect = el.getBoundingClientRect();
      if (e.clientY >= rect.top && e.clientY <= rect.bottom) {
        const ids = visibleRooms.map((r) => r.id);
        const fromIdx = ids.indexOf(roomId);
        const toIdx = ids.indexOf(candidate.id);
        if (fromIdx !== -1 && toIdx !== -1 && fromIdx !== toIdx) {
          ids.splice(fromIdx, 1);
          ids.splice(toIdx, 0, roomId);
          setRooms((prev) =>
            prev.map((r) => {
              const nextOrder = ids.indexOf(r.id);
              return nextOrder === -1 ? r : { ...r, order: nextOrder };
            })
          );
          roomDragOriginY.current = e.clientY;
          setRoomDragOffsetY(0);
        }
        break;
      }
    }
  };

  const handleRoomDragEnd = () => {
    if (!draggingRoomId) return;
    setDraggingRoomId(null);
    setRoomDragOffsetY(0);
  };

  const cycleDeviceSpan = (id: string) => {
    setDevices((prev) =>
      prev.map((d) => {
        if (d.id !== id) return d;
        const nextIdx = (SPAN_CYCLE.indexOf(d.span) + 1) % SPAN_CYCLE.length;
        return { ...d, span: SPAN_CYCLE[nextIdx] };
      })
    );
  };

  const handleSaveRoom = (data: { name: string; icon: RoomIconId }) => {
    if (roomSheet.mode === 'create') {
      const newRoom: RoomItem = {
        id: `room-${Date.now()}`,
        name: data.name,
        icon: data.icon,
        order: rooms.length,
      };
      setRooms((prev) => [...prev, newRoom]);
    } else if (roomSheet.room) {
      const targetId = roomSheet.room.id;
      setRooms((prev) =>
        prev.map((r) =>
          r.id === targetId ? { ...r, name: data.name, icon: data.icon } : r
        )
      );
    }
  };

  const handleDeleteRoom = (roomId: string) => {
    setDevices((prev) =>
      prev.map((d) => (d.roomId === roomId ? { ...d, roomId: '' } : d))
    );
    setRooms((prev) => prev.filter((r) => r.id !== roomId));
    if (selectedRoomId === roomId) {
      setSelectedRoomId(null);
    }
  };

  const startLongPress = (room: RoomItem) => {
    if (editMode) return;
    longPressTimer.current = window.setTimeout(() => {
      setRoomSheet({ open: true, mode: 'edit', room });
    }, 400);
  };

  const cancelLongPress = () => {
    if (longPressTimer.current) {
      window.clearTimeout(longPressTimer.current);
      longPressTimer.current = null;
    }
  };

  if (selectedDevice) {
    return (
      <>
        <DeviceDetailScreen
          device={selectedDevice}
          onBack={() => setSelectedDeviceId(null)}
          onUpdate={updateDevice}
        />
        <AppLockOverlay
          open={appLock.isLocked}
          pin={appLock.pin}
          biometricEnabled={appLock.biometricEnabled}
          onUnlock={() => setAppLock((prev) => ({ ...prev, isLocked: false }))}
        />
      </>
    );
  }

  if (settingsOpen) {
    return (
      <>
        <SettingsScreen
          roomsCount={rooms.length}
          appLock={appLock}
          micSensitivity={micSensitivity}
          voiceCalibrated={voiceCalibrated}
          securityAlertsEnabled={securityAlertsEnabled}
          backupSyncEnabled={backupSyncEnabled}
          onBack={() => setSettingsOpen(false)}
          onUpdateAppLock={setAppLock}
          onPreviewLockScreen={() =>
            setAppLock((prev) => ({ ...prev, isLocked: true }))
          }
          onUpdateMicSensitivity={setMicSensitivity}
          onCalibrateVoice={() => setVoiceCalibrated(true)}
          onToggleSecurityAlerts={() => setSecurityAlertsEnabled((v) => !v)}
          onToggleBackupSync={() => setBackupSyncEnabled((v) => !v)}
        />
        <AppLockOverlay
          open={appLock.isLocked}
          pin={appLock.pin}
          biometricEnabled={appLock.biometricEnabled}
          onUnlock={() => setAppLock((prev) => ({ ...prev, isLocked: false }))}
        />
      </>
    );
  }

  return (
    <div dir="rtl" className="relative min-h-screen bg-[#08090B] text-[#E3E2E7] pb-28">

      {/* ==================== ROOM DETAIL PAGE ==================== */}
      {selectedRoom ? (
        <>
          <header
            className="sticky top-0 z-30 ava-glass-header border-b border-white/[0.06]"
            style={{ paddingTop: 'max(10px, env(safe-area-inset-top))' }}
          >
            <div className="mx-auto flex max-w-[460px] items-center justify-between px-4 py-3">
              <button
                type="button"
                onClick={() => setSelectedRoomId(null)}
                aria-label="بازگشت"
                className="flex h-10 w-10 items-center justify-center rounded-full border border-white/[0.08] bg-[#141619] text-[#F5F5F7] active:scale-95"
              >
                <ArrowRight className="h-5 w-5" />
              </button>

              <div className="text-center">
                <h1 className="text-[18px] font-bold">{selectedRoom.name}</h1>
                <p className="text-[11px] text-[#9A9AA6] tabular-nums">
                  {getRoomDevices(selectedRoom.id).length} دستگاه
                </p>
              </div>

              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => toggleRoomPower(selectedRoom.id)}
                  aria-label="کلید برق اتاق"
                  className={[
                    'flex h-10 w-10 items-center justify-center rounded-full border transition-colors active:scale-95',
                    isRoomAnyOn(selectedRoom.id)
                      ? 'border-[#FF8A00]/50 bg-[#FF8A00] text-black'
                      : 'border-white/[0.08] bg-[#141619] text-[#9A9AA6]',
                  ].join(' ')}
                >
                  <Power className="h-4 w-4" />
                </button>
                <button
                  type="button"
                  onClick={() =>
                    setRoomSheet({
                      open: true,
                      mode: 'edit',
                      room: selectedRoom,
                    })
                  }
                  aria-label="تنظیمات اتاق"
                  className="flex h-10 w-10 items-center justify-center rounded-full border border-white/[0.08] bg-[#141619] text-[#F5F5F7] active:scale-95"
                >
                  <MoreHorizontal className="h-5 w-5" />
                </button>
              </div>
            </div>
          </header>

          <main className="mx-auto max-w-[460px] space-y-5 px-4 pt-5">
            <div className="flex items-center justify-between gap-2.5">
              <button
                type="button"
                onClick={() => setEditMode((v) => !v)}
                className={[
                  'flex flex-1 items-center justify-center gap-1.5 h-10 rounded-xl border text-[13px] font-semibold transition-colors',
                  editMode
                    ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                    : 'border-white/[0.08] bg-[#141619] text-[#F5F5F7]',
                ].join(' ')}
              >
                {editMode ? (
                  <>
                    <Check className="h-4 w-4" />
                    <span>انجام شد</span>
                  </>
                ) : (
                  <>
                    <SlidersHorizontal className="h-4 w-4" />
                    <span>چیدمان / اندازه</span>
                  </>
                )}
              </button>

              <button
                type="button"
                onClick={() =>
                  setInfoSheet({
                    open: true,
                    title: 'افزودن دستگاه',
                    subtitle: `این جریان در فازهای بعدی به اتاق «${selectedRoom.name}» متصل می‌شود.`,
                  })
                }
                className="flex flex-1 items-center justify-center gap-1.5 h-10 rounded-xl border border-[#FF8A00]/50 bg-[#141619] text-[13px] font-semibold text-[#FF8A00] active:scale-95"
              >
                <Plus className="h-4 w-4" />
                <span>افزودن دستگاه</span>
              </button>
            </div>

            <DraggableBentoGrid
              devices={getRoomDevices(selectedRoom.id)}
              editMode={editMode}
              onToggleDevice={toggleDevice}
              onOpenDevice={(d) => setSelectedDeviceId(d.id)}
              onReorder={(ids) => reorderRoomDevices(selectedRoom.id, ids)}
              onCycleSpan={cycleDeviceSpan}
              onPatchDevice={updateDevice}
            />
          </main>
        </>
      ) : (
        /* ==================== MAIN DASHBOARD ==================== */
        <>
          {/* Sticky Frosted Glass Header (Exact Stitch Placement) */}
          <header
            className="sticky top-0 z-30 ava-glass-header border-b border-white/[0.06]"
            style={{ paddingTop: 'max(10px, env(safe-area-inset-top))' }}
          >
            <div className="mx-auto max-w-[460px] px-4 pt-2 pb-3">
              <div className="mb-3 flex items-center justify-between">
                {/* Right (RTL start): Title */}
                <h1 className="whitespace-nowrap text-[24px] font-extrabold tracking-tight text-[#F5F5F7]">
                  {activeTab === 'home' ? 'خانه' : 'اتوماسیون'}
                </h1>

                {/* Left (RTL end): Contextual Action + Profile icon */}
                <div className="flex shrink-0 items-center gap-2">
                  {activeTab === 'automation' && (
                    <button
                      type="button"
                      onClick={() => setAutoEditor({ open: true, id: null })}
                      className="flex h-9 shrink-0 items-center gap-1 whitespace-nowrap rounded-full bg-[#FF8A00] px-3.5 text-[12px] font-bold text-black active:scale-95"
                    >
                      <Plus className="h-4 w-4 shrink-0" />
                      <span>جدید</span>
                    </button>
                  )}
                  {activeTab === 'home' && (
                    <div className="relative">
                      <button
                        type="button"
                        onClick={() => setPlusMenuOpen((v) => !v)}
                        aria-label="افزودن"
                        className="flex h-10 w-10 items-center justify-center rounded-full border border-white/[0.08] bg-[#141619] text-[#F5F5F7] transition-colors hover:border-[#FF8A00]/60 active:scale-95"
                      >
                        <Plus className="h-5 w-5" />
                      </button>

                      {plusMenuOpen && (
                        <>
                          <div
                            className="fixed inset-0 z-30"
                            onClick={() => setPlusMenuOpen(false)}
                          />
                          <div className="absolute left-0 top-12 z-40 w-44 rounded-[16px] border border-white/[0.08] bg-[#141619] p-1.5 shadow-[0_16px_40px_rgba(0,0,0,0.65)]">
                            <button
                              type="button"
                              onClick={() => {
                                setPlusMenuOpen(false);
                                setRoomSheet({
                                  open: true,
                                  mode: 'create',
                                  room: null,
                                });
                              }}
                              className="flex w-full items-center gap-2 rounded-[10px] px-3 py-2.5 text-[13px] font-medium text-[#F5F5F7] hover:bg-white/[0.06]"
                            >
                              <LayoutGrid className="h-4 w-4 text-[#FF8A00]" />
                              <span>+ اتاق جدید</span>
                            </button>
                            <button
                              type="button"
                              onClick={() => {
                                setPlusMenuOpen(false);
                                setInfoSheet({
                                  open: true,
                                  title: 'افزودن دستگاه',
                                  subtitle:
                                    'فهرست ۵۰ دستگاه هوشمند در فازهای ۲ تا ۵ متصل می‌شود.',
                                });
                              }}
                              className="flex w-full items-center gap-2 rounded-[10px] px-3 py-2.5 text-[13px] font-medium text-[#F5F5F7] hover:bg-white/[0.06]"
                            >
                              <Plus className="h-4 w-4 text-[#FF8A00]" />
                              <span>افزودن دستگاه</span>
                            </button>
                          </div>
                        </>
                      )}
                    </div>
                  )}

                  <button
                    type="button"
                    onClick={() => setSettingsOpen(true)}
                    aria-label="پروفایل و تنظیمات"
                    className="flex h-10 w-10 items-center justify-center rounded-full border border-white/[0.08] bg-[#141619] text-[#F5F5F7] transition-colors hover:border-[#FF8A00]/60 active:scale-95"
                  >
                    <User className="h-5 w-5" />
                  </button>
                </div>
              </div>

              {/* Horizontal Scrollable Category Filter Chips WITH Icons */}
              {activeTab === 'home' && (
                <div className="no-scrollbar -mx-4 flex items-center gap-2 overflow-x-auto px-4 pb-1">
                  {CATEGORY_CHIPS.map((chip) => {
                    const active = activeCategory === chip.id;
                    return (
                      <button
                        key={chip.id}
                        type="button"
                        onClick={() => setActiveCategory(chip.id)}
                        className={[
                          'inline-flex h-9 shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full border px-3.5 text-[13px] font-semibold transition-colors',
                          active
                            ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                            : 'border-[#2A2A32] bg-[#18181C] text-[#F5F5F7] hover:border-white/20',
                        ].join(' ')}
                      >
                        <CategoryIcon
                          id={chip.icon}
                          className={[
                            'h-4 w-4',
                            active ? 'text-black' : 'text-[#9A9AA6]',
                          ].join(' ')}
                        />
                        <span>{chip.label}</span>
                      </button>
                    );
                  })}
                </div>
              )}
            </div>
          </header>

          <main className="mx-auto w-full max-w-[460px] px-4 pt-5">
            {activeTab === 'home' ? (
              <div className="space-y-6">
                {/* 2-Row Horizontal Scrollable Scenes Grid (Stitch Match) */}
                {activeCategory === 'all' && (
                  <section>
                    <div className="mb-3 flex items-center justify-between">
                      <h2 className="text-[16px] font-bold text-[#F5F5F7]">
                        صحنه‌ها
                      </h2>
                      <button
                        type="button"
                        onClick={() =>
                          setInfoSheet({
                            open: true,
                            title: 'مدیریت صحنه‌ها',
                            subtitle:
                              'ویرایش و ساخت سناریوهای جدید در فاز ۶ تکمیل می‌شود.',
                          })
                        }
                        className="text-[13px] font-semibold text-[#FF8A00]"
                      >
                        ویرایش
                      </button>
                    </div>

                    <div className="no-scrollbar -mx-4 overflow-x-auto">
                      <div className="inline-grid grid-flow-col grid-rows-2 auto-cols-[164px] gap-2.5 px-4">
                        {scenes.map((sc) => (
                          <button
                            key={sc.id}
                            type="button"
                            onClick={() => toggleScene(sc.id)}
                            className={[
                              'scene-card flex w-full items-center gap-2.5 rounded-2xl p-3 text-right',
                              sc.isOn ? 'is-on' : '',
                            ].join(' ')}
                          >
                            <div
                              className={[
                                'flex h-9 w-9 shrink-0 items-center justify-center rounded-xl transition-colors',
                                sc.isOn
                                  ? 'bg-[#FF8A00] text-black'
                                  : 'border border-white/[0.08] bg-[#0D0F12] text-[#9A9AA6]',
                              ].join(' ')}
                            >
                              <SceneIcon id={sc.icon} />
                            </div>
                            <div className="min-w-0">
                              <p className="truncate text-[13px] font-semibold text-[#F5F5F7]">
                                {sc.name}
                              </p>
                              <p
                                className={[
                                  'truncate text-[11px]',
                                  sc.isOn ? 'text-[#FF8A00]' : 'text-[#9A9AA6]',
                                ].join(' ')}
                              >
                                {sc.subtitle}
                              </p>
                            </div>
                          </button>
                        ))}
                      </div>
                    </div>
                  </section>
                )}

                {/* Rooms Header + Edit Rooms Toggle (Exact Stitch Placement) */}
                {activeCategory === 'all' && (
                  <div className="flex items-center justify-between -mb-2">
                    <h2 className="text-[13px] font-bold tracking-wide text-[#9A9AA6]">
                      اتاق‌ها
                    </h2>
                    <button
                      type="button"
                      onClick={() => {
                        setEditMode((v) => !v);
                        setDraggingRoomId(null);
                        setRoomDragOffsetY(0);
                      }}
                      className={[
                        'rounded-full border px-3 py-1 text-[12px] font-semibold transition-all',
                        editMode
                          ? 'border-[#FF8A00] bg-[#FF8A00] text-black'
                          : 'border-white/[0.08] bg-[#141619] text-[#FF8A00]',
                      ].join(' ')}
                    >
                      {editMode ? 'انجام شد' : 'ویرایش چیدمان'}
                    </button>
                  </div>
                )}

                {/* Room Sections (with Pointer-Events Room Drag-to-Reorder in Edit Mode) */}
                <div className="space-y-6">
                  {visibleRooms.map((room, rIdx) => {
                    const roomDevices = getRoomDevices(room.id);
                    if (activeCategory !== 'all' && roomDevices.length === 0) {
                      return null;
                    }
                    const anyOn = isRoomAnyOn(room.id);
                    const isRoomDragging = draggingRoomId === room.id;

                    return (
                      <section
                        key={room.id}
                        ref={(el) => {
                          roomRefs.current[room.id] = el;
                        }}
                        className={[
                          'space-y-3 rounded-[22px] transition-colors',
                          editMode
                            ? 'border border-[#FF8A00]/40 bg-[#141619]/60 p-3'
                            : '',
                        ].join(' ')}
                        style={
                          isRoomDragging
                            ? {
                                transform: `translate3d(0, ${roomDragOffsetY}px, 0) scale(1.02)`,
                                transition: 'none',
                                zIndex: 35,
                                position: 'relative',
                              }
                            : undefined
                        }
                      >
                        {/* Room Header */}
                        <div
                          onPointerDown={() => startLongPress(room)}
                          onPointerUp={cancelLongPress}
                          onPointerLeave={cancelLongPress}
                          className="flex items-center justify-between select-none"
                        >
                          <div className="flex min-w-0 items-center gap-2">
                            {editMode && (
                              <button
                                type="button"
                                onPointerDown={(e) =>
                                  handleRoomDragStart(e, room.id)
                                }
                                onPointerMove={(e) =>
                                  handleRoomDragMove(e, room.id)
                                }
                                onPointerUp={handleRoomDragEnd}
                                onPointerCancel={handleRoomDragEnd}
                                aria-label={`جابه‌جایی ${room.name}`}
                                className="flex h-8 w-7 shrink-0 touch-none cursor-grab items-center justify-center rounded-lg text-[#FF8A00] active:cursor-grabbing"
                              >
                                <GripVertical className="h-4 w-4" />
                              </button>
                            )}

                            <button
                              type="button"
                              onClick={() => {
                                if (!editMode) setSelectedRoomId(room.id);
                              }}
                              className="flex min-w-0 items-center gap-2.5 text-right active:opacity-80"
                            >
                              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-[10px] border border-white/[0.08] bg-[#141619] text-[#FF8A00]">
                                <RoomIcon id={room.icon} className="h-4 w-4" />
                              </span>
                              <div className="min-w-0">
                                <div className="flex items-center gap-1">
                                  <h2 className="truncate text-[16px] font-bold">
                                    {room.name}
                                  </h2>
                                  <ChevronLeft className="h-4 w-4 shrink-0 text-[#9A9AA6]" />
                                </div>
                                <p className="text-[11px] font-medium text-[#9A9AA6] tabular-nums">
                                  {roomDevices.length} دستگاه
                                </p>
                              </div>
                            </button>
                          </div>

                          {editMode ? (
                            <div className="flex shrink-0 items-center gap-1.5">
                              <button
                                type="button"
                                disabled={rIdx === 0}
                                onClick={() => moveRoomStep(room.id, -1)}
                                aria-label="انتقال به بالا"
                                className="flex h-7 w-7 items-center justify-center rounded-lg border border-white/[0.08] bg-[#0D0F12] text-[#F5F5F7] disabled:opacity-30"
                              >
                                <ArrowUp className="h-3.5 w-3.5" />
                              </button>
                              <button
                                type="button"
                                disabled={rIdx === visibleRooms.length - 1}
                                onClick={() => moveRoomStep(room.id, 1)}
                                aria-label="انتقال به پایین"
                                className="flex h-7 w-7 items-center justify-center rounded-lg border border-white/[0.08] bg-[#0D0F12] text-[#F5F5F7] disabled:opacity-30"
                              >
                                <ArrowDown className="h-3.5 w-3.5" />
                              </button>
                              <button
                                type="button"
                                onClick={() =>
                                  setRoomSheet({
                                    open: true,
                                    mode: 'edit',
                                    room,
                                  })
                                }
                                className="h-7 rounded-lg bg-[#FF8A00] px-2.5 text-[11px] font-bold text-black"
                              >
                                ویرایش
                              </button>
                            </div>
                          ) : (
                            <button
                              type="button"
                              onClick={() => toggleRoomPower(room.id)}
                              aria-label={`کلید برق ${room.name}`}
                              className={[
                                'flex h-8 w-8 shrink-0 items-center justify-center rounded-full border transition-colors',
                                anyOn
                                  ? 'border-[#FF8A00]/60 bg-[#FF8A00] text-black'
                                  : 'border-[#2A2A32] bg-[#18181C] text-[#9A9AA6] hover:border-[#FF8A00]/60 hover:text-white',
                              ].join(' ')}
                            >
                              <Power className="h-4 w-4" />
                            </button>
                          )}
                        </div>

                        {/* Bento Grid with 1:1 Pointer Drag-to-Reorder */}
                        <DraggableBentoGrid
                          devices={roomDevices}
                          editMode={editMode}
                          onToggleDevice={toggleDevice}
                          onOpenDevice={(d) => setSelectedDeviceId(d.id)}
                          onReorder={(ids) => reorderRoomDevices(room.id, ids)}
                          onCycleSpan={cycleDeviceSpan}
                          onPatchDevice={updateDevice}
                        />
                      </section>
                    );
                  })}
                </div>
              </div>
            ) : (
              <AutomationScreen
                automations={automations}
                sleepSync={sleepSync}
                devices={devices}
                onToggleAutomation={(id) =>
                  setAutomations((prev) =>
                    prev.map((a) =>
                      a.id === id ? { ...a, enabled: !a.enabled } : a
                    )
                  )
                }
                onSaveAutomation={(item) =>
                  setAutomations((prev) => {
                    const exists = prev.some((a) => a.id === item.id);
                    return exists
                      ? prev.map((a) => (a.id === item.id ? item : a))
                      : [...prev, item];
                  })
                }
                onDeleteAutomation={(id) =>
                  setAutomations((prev) => prev.filter((a) => a.id !== id))
                }
                onUpdateSleepSync={setSleepSync}
                editorOpen={autoEditor.open}
                editingId={autoEditor.id}
                onOpenEditor={(id) => setAutoEditor({ open: true, id })}
                onCloseEditor={() => setAutoEditor({ open: false, id: null })}
              />
            )}
          </main>
        </>
      )}

      {/* Fixed Bottom Navigation Bar */}
      <BottomNav
        activeTab={activeTab}
        onSelectTab={(tab) => {
          setSelectedRoomId(null);
          setActiveTab(tab);
        }}
        onOpenAvaLive={() => setAvaLiveOpen(true)}
      />

      {/* Full-Screen AVA Live Voice Overlay (Stitch Gemini Live UI) */}
      <AvaLiveOverlay
        open={avaLiveOpen}
        onClose={() => setAvaLiveOpen(false)}
        onCommand={handleAvaCommand}
      />

      {/* Mandatory App Lock Overlay (PIN + Biometrics) */}
      <AppLockOverlay
        open={appLock.isLocked}
        pin={appLock.pin}
        biometricEnabled={appLock.biometricEnabled}
        onUnlock={() => setAppLock((prev) => ({ ...prev, isLocked: false }))}
      />

      {/* Room Create / Settings Sheet */}
      <RoomSettingsSheet
        open={roomSheet.open}
        mode={roomSheet.mode}
        room={roomSheet.room}
        onClose={() => setRoomSheet((s) => ({ ...s, open: false }))}
        onSave={handleSaveRoom}
        onDelete={handleDeleteRoom}
      />

      {/* Lightweight Info / Placeholder BottomSheet */}
      <BottomSheet
        open={infoSheet.open}
        title={infoSheet.title}
        subtitle={infoSheet.subtitle}
        onClose={() => setInfoSheet((s) => ({ ...s, open: false }))}
      >
        <button
          type="button"
          onClick={() => setInfoSheet((s) => ({ ...s, open: false }))}
          className="w-full rounded-[14px] bg-[#FF8A00] py-3 text-[14px] font-bold text-black"
        >
          متوجه شدم
        </button>
      </BottomSheet>
    </div>
  );
};

export default App;

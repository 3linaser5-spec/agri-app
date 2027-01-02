import 'dart:math' as math;

import 'irrigation_field_geometry.dart';

/// وحدات المساحة المدعومة في حاسبة الري.
enum AreaUnit { feddan, hectare, squareMeter }

/// حسابات هيدروليكية لتصميم شبكات الري (تنقيط، رش، سطحي، محوري).
///
/// كل الدوال هنا نقية (بدون واجهة ولا قاعدة بيانات) وبترجع null لو
/// المدخلات غير صالحة، عشان تتختبر بسهولة وما تكسرش التطبيق.
class IrrigationCalc {
  IrrigationCalc._();

  static const double feddanM2 = 4200;
  static const double hectareM2 = 10000;

  /// الأقطار الخارجية الاسمية التجارية (مم).
  static const List<double> standardDiametersMm = <double>[
    16,
    20,
    25,
    32,
    40,
    50,
    63,
    75,
    90,
    110,
    125,
    160,
    200,
    250,
    315,
  ];

  /// قطر داخلي تقريبي (مم) مقابل القطر الخارجي الاسمي (مم) لمواسير PVC/PE
  /// الشائعة (PN10 تقريبًا). الحساب الهيدروليكي لازم يستخدم القطر الداخلي.
  static final Map<double, double> internalDiametersMm = <double, double>{
    12: 10.0,
    16: 13.6,
    20: 17.0,
    25: 22.0,
    32: 28.8,
    40: 36.4,
    50: 46.4,
    63: 59.0,
    75: 70.4,
    90: 84.4,
    100: 90.0,
    110: 103.6,
    125: 117.6,
    150: 135.0,
    160: 150.6,
    200: 188.2,
    250: 235.4,
    315: 296.6,
  };

  /// القطر الداخلي التقريبي (مم) من القطر الخارجي الاسمي.
  /// لو القطر غير موجود في الجدول يستخدم 90% من القطر الاسمي.
  static double internalDiameterMm(double nominalMm) {
    if (!_pos(nominalMm)) return 0;
    return internalDiametersMm[nominalMm] ?? nominalMm * 0.9;
  }

  /// معامل C لمعادلة هازن-ويليامز حسب مادة الماسورة.
  static double hazenWilliamsCForMaterial(String material) {
    final m = material.trim().toLowerCase();
    if (m.contains('pvc')) return 150;
    if (m == 'pe' || m.contains('hdpe') || m.contains('ldpe') || m.contains('polyethylene')) {
      return 140;
    }
    if (m.contains('steel') || m.contains('iron') || m.contains('حديد')) return 120;
    if (m.contains('concrete') || m.contains('خرسان')) return 110;
    return 140;
  }

  /// نسبة تصرف آخر نقاط من ضغط التشغيل بعد خصم الفواقد.
  static double endEmitterFlowPct({
    required double operatingHeadM,
    required double lateralLossM,
    double otherLossM = 0,
    double elevationRiseM = 0,
  }) {
    if (!_pos(operatingHeadM)) return 0;
    final available = operatingHeadM - lateralLossM - otherLossM - elevationRiseM;
    return math.sqrt(math.max(0, available) / operatingHeadM) * 100;
  }

  static bool _pos(double v) => v.isFinite && v > 0;

  static double areaToM2(double value, AreaUnit unit) {
    switch (unit) {
      case AreaUnit.feddan:
        return value * feddanM2;
      case AreaUnit.hectare:
        return value * hectareM2;
      case AreaUnit.squareMeter:
        return value;
    }
  }

  // ───────────────────── احتياج المياه ─────────────────────

  /// ETc = ETo × Kc (مم/يوم).
  static double? etc(double eto, double kc) {
    if (!_pos(eto) || !_pos(kc)) return null;
    return eto * kc;
  }

  static WaterNeed? waterNeed({
    required double areaM2,
    required double etcMmDay,
    required double efficiency,
    required double intervalDays,
  }) {
    if (!_pos(areaM2) || !_pos(etcMmDay) || !_pos(intervalDays)) return null;
    if (!_pos(efficiency) || efficiency > 1) return null;
    if (intervalDays < 1) return null;
    final grossDaily = etcMmDay / efficiency;
    final perIrrigation = grossDaily * intervalDays;
    return WaterNeed(
      grossDailyMm: grossDaily,
      grossPerIrrigationMm: perIrrigation,
      dailyVolumeM3: grossDaily * areaM2 / 1000,
      perIrrigationVolumeM3: perIrrigation * areaM2 / 1000,
    );
  }

  // ───────────────────── الأنابيب ─────────────────────

  /// سرعة المياه في الأنبوب (م/ث).
  static double velocity(double flowM3h, double diameterMm) {
    if (flowM3h <= 0 || diameterMm <= 0) return 0;
    final d = diameterMm / 1000;
    return (flowM3h / 3600) / (math.pi * d * d / 4);
  }

  /// فاقد الضغط بمعادلة هازن-ويليامز (متر ماء).
  static double hazenWilliamsLoss({
    required double flowM3h,
    required double diameterMm,
    required double lengthM,
    double c = 140,
  }) {
    if (flowM3h <= 0 || diameterMm <= 0 || lengthM <= 0 || c <= 0) return 0;
    final q = flowM3h / 3600;
    final d = diameterMm / 1000;
    final num top = 10.67 * lengthM * math.pow(q, 1.852);
    final num bottom = math.pow(c, 1.852) * math.pow(d, 4.87);
    return (top / bottom).toDouble();
  }

  /// معامل كريستيانسن للأنابيب ذات المخارج المتعددة.
  static double christiansenF(int outlets) {
    if (outlets <= 1) return 1;
    const m = 1.852;
    final n = outlets.toDouble();
    return 1 / (m + 1) + 1 / (2 * n) + math.sqrt(m - 1) / (6 * n * n);
  }

  /// أصغر قطر تجاري (خارجي اسمي) يحقق حد السرعة (وحد الفاقد لو اتحدد).
  /// السرعة والفاقد بيتحسبوا بالقطر الداخلي التقريبي.
  static PipeChoice pickDiameter({
    required double flowM3h,
    required double lengthM,
    double maxVelocityMs = 1.5,
    double? maxLossM,
    double c = 140,
  }) {
    PipeChoice? last;
    for (final d in standardDiametersMm) {
      final inner = internalDiameterMm(d);
      final v = velocity(flowM3h, inner);
      final loss = hazenWilliamsLoss(
        flowM3h: flowM3h,
        diameterMm: inner,
        lengthM: lengthM,
        c: c,
      );
      final ok = v <= maxVelocityMs && (maxLossM == null || loss <= maxLossM);
      last = PipeChoice(
        diameterMm: d,
        internalDiameterMm: inner,
        velocityMs: v,
        lossM: loss,
        ok: ok,
      );
      if (ok) return last;
    }
    return last!;
  }

  // ───────────────────── الري بالتنقيط ─────────────────────

  static DripResult? drip({
    required double areaM2,
    required double rowSpacingM,
    required double plantSpacingM,
    required int emittersPerPlant,
    required double emitterLph,
    required double etcMmDay,
    required double efficiency,
    required double intervalDays,
    required double availableHours,
    required int sectors,
    int concurrentSectors = 1,
    required double lateralLengthM,
    required double lateralDiameterMm,
    required double operatingHeadM,
    DripFieldLayout? fieldLayout,
    double otherLossM = 0,
    double elevationRiseM = 0,
    double lateralC = 150,
  }) {
    if (!_pos(rowSpacingM) ||
        !_pos(plantSpacingM) ||
        !_pos(emitterLph) ||
        !_pos(availableHours) ||
        !_pos(lateralLengthM) ||
        !_pos(lateralDiameterMm) ||
        !_pos(operatingHeadM) ||
        otherLossM < 0 ||
        elevationRiseM < 0 ||
        emittersPerPlant < 1 ||
        sectors < 1 ||
        concurrentSectors < 1 ||
        concurrentSectors > sectors) {
      return null;
    }
    if (fieldLayout != null &&
        ((fieldLayout.rowSpacingM - rowSpacingM).abs() > 1e-9 ||
            (fieldLayout.plantSpacingM - plantSpacingM).abs() > 1e-9 ||
            fieldLayout.laterals.length < sectors)) {
      return null;
    }
    final designAreaM2 = fieldLayout?.areaM2 ?? areaM2;
    final lateralInnerMm = internalDiameterMm(lateralDiameterMm);
    final need = waterNeed(
      areaM2: designAreaM2,
      etcMmDay: etcMmDay,
      efficiency: efficiency,
      intervalDays: intervalDays,
    );
    if (need == null) return null;

    final plants =
        fieldLayout?.totalPlants.toDouble() ??
        designAreaM2 / (rowSpacingM * plantSpacingM);
    final totalEmitters = plants * emittersPerPlant;
    final litersPerPlant =
        need.grossPerIrrigationMm * rowSpacingM * plantSpacingM;
    final runtime = litersPerPlant / (emittersPerPlant * emitterLph);
    final batchCount = (sectors / concurrentSectors).ceil();
    final totalRuntime = batchCount * runtime;
    final sectorPlants = fieldLayout == null
        ? List<double>.filled(sectors, plants / sectors)
        : _balancedSectorPlantCounts(fieldLayout, sectors);
    final sectorFlows = sectorPlants
        .map((count) => count * emittersPerPlant * emitterLph / 1000)
        .toList(growable: false);
    final totalFlow = sectorFlows.fold<double>(0, (sum, flow) => sum + flow);
    final averageSectorFlow = totalFlow / sectors;
    final maxSectorFlow = sectorFlows.reduce(math.max);
    var designFlow = 0.0;
    for (
      var batchStart = 0;
      batchStart < sectors;
      batchStart += concurrentSectors
    ) {
      final batchEnd = math.min(sectors, batchStart + concurrentSectors);
      final batchFlow = sectorFlows
          .sublist(batchStart, batchEnd)
          .fold<double>(0, (sum, flow) => sum + flow);
      designFlow = math.max(designFlow, batchFlow);
    }

    final hydraulicLengthM = fieldLayout?.maxLateralLengthM ?? lateralLengthM;
    final emittersPerLateral = fieldLayout == null
        ? math.max(
            1,
            (hydraulicLengthM / plantSpacingM * emittersPerPlant).round(),
          )
        : fieldLayout.maxPlantCountPerLateral * emittersPerPlant;
    final lateralFlow = emittersPerLateral * emitterLph / 1000;
    final lateralLoss =
        hazenWilliamsLoss(
          flowM3h: lateralFlow,
          diameterMm: lateralInnerMm,
          lengthM: hydraulicLengthM,
          c: lateralC,
        ) *
        christiansenF(emittersPerLateral);

    // التباين المسموح 20% من ضغط التشغيل، نصيب الخط الفرعي منه 55%
    final allowedLoss = 0.2 * operatingHeadM * 0.55;
    final endFlowPct = endEmitterFlowPct(
      operatingHeadM: operatingHeadM,
      lateralLossM: lateralLoss,
      otherLossM: otherLossM,
      elevationRiseM: elevationRiseM,
    );

    return DripResult(
      need: need,
      plants: plants,
      totalEmitters: totalEmitters,
      litersPerPlantPerIrrigation: litersPerPlant,
      runtimeHoursPerSector: runtime,
      concurrentSectors: concurrentSectors,
      runtimeHoursPerBatch: runtime,
      totalRuntimeHours: totalRuntime,
      maxSectors: (availableHours / runtime).floor() * concurrentSectors,
      sectorsOk: totalRuntime <= availableHours + 1e-9,
      totalFlowM3h: totalFlow,
      sectorFlowM3h: averageSectorFlow,
      sectorFlowsM3h: List<double>.unmodifiable(sectorFlows),
      maxSectorFlowM3h: maxSectorFlow,
      designFlowM3h: designFlow,
      lateralFlowM3h: lateralFlow,
      lateralLossM: lateralLoss,
      allowedLateralLossM: allowedLoss,
      lateralOk: lateralLoss <= allowedLoss,
      endEmitterFlowPct: endFlowPct,
      lateralTotalLengthM:
          fieldLayout?.totalLateralLengthM ?? designAreaM2 / rowSpacingM,
      lateralInternalDiameterMm: lateralInnerMm,
    );
  }

  static List<double> _balancedSectorPlantCounts(
    DripFieldLayout layout,
    int sectors,
  ) {
    final plantsPerLateral = layout.laterals
        .map((lateral) => lateral.plantsCount(layout.plantSpacingM))
        .toList(growable: false);
    final totalPlants = plantsPerLateral.fold<int>(
      0,
      (sum, count) => sum + count,
    );
    final result = List<double>.filled(sectors, 0);
    var lateralIndex = 0;
    var assignedPlants = 0;
    for (var sector = 0; sector < sectors; sector++) {
      final remainingSectors = sectors - sector;
      final targetPlants = (totalPlants * (sector + 1) / sectors).round();
      while (lateralIndex < plantsPerLateral.length) {
        final remainingLaterals = plantsPerLateral.length - lateralIndex;
        if (remainingLaterals < remainingSectors) break;
        result[sector] += plantsPerLateral[lateralIndex];
        assignedPlants += plantsPerLateral[lateralIndex];
        lateralIndex++;
        if (assignedPlants >= targetPlants &&
            plantsPerLateral.length - lateralIndex >= remainingSectors - 1) {
          break;
        }
      }
    }
    while (lateralIndex < plantsPerLateral.length) {
      result[sectors - 1] += plantsPerLateral[lateralIndex++];
    }
    return result;
  }

  // ───────────────────── الري بالرش ─────────────────────

  static SprinklerResult? sprinkler({
    required double areaM2,
    required double sprinklerM3h,
    required double spacingAlongM,
    required double spacingAcrossM,
    required double etcMmDay,
    required double efficiency,
    required double intervalDays,
    required double availableHours,
    required int sectors,
    double? infiltrationMmH,
    double? fieldWidthM,
    double? fieldLengthM,
    double operatingHeadM = 30,
  }) {
    if (!_pos(sprinklerM3h) ||
        !_pos(spacingAlongM) ||
        !_pos(spacingAcrossM) ||
        !_pos(availableHours) ||
        !_pos(operatingHeadM) ||
        sectors < 1) {
      return null;
    }
    if ((fieldWidthM != null && !_pos(fieldWidthM)) ||
        (fieldLengthM != null && !_pos(fieldLengthM))) {
      return null;
    }
    if (infiltrationMmH != null && !_pos(infiltrationMmH)) return null;
    final need = waterNeed(
      areaM2: areaM2,
      etcMmDay: etcMmDay,
      efficiency: efficiency,
      intervalDays: intervalDays,
    );
    if (need == null) return null;

    final cell = spacingAlongM * spacingAcrossM;
    final rate = sprinklerM3h * 1000 / cell;
    final runtime = need.grossPerIrrigationMm / rate;

    // عدد الرشاشات من أبعاد الحقل: أعمدة على العرض وصفوف على الطول.
    final bool hasDims = fieldWidthM != null && fieldLengthM != null;
    final int columns = hasDims ? math.max(1, (fieldWidthM / spacingAcrossM).ceil()) : 0;
    final int rows = hasDims ? math.max(1, (fieldLengthM / spacingAlongM).ceil()) : 0;
    final count = hasDims ? columns * rows : (areaM2 / cell).ceil();
    final totalFlow = count * sprinklerM3h;

    double? lateralFlowM3h;
    double? lateralLossM;
    double? allowedLateralLossM;
    double? lateralPipeMm;
    var lateralOk = true;
    if (hasDims) {
      final perLateral = rows;
      final lateralFlow = perLateral * sprinklerM3h;
      final lateral = pickDiameter(
        flowM3h: lateralFlow,
        lengthM: fieldLengthM,
        c: 150,
      );
      final loss = hazenWilliamsLoss(
            flowM3h: lateralFlow,
            diameterMm: lateral.internalDiameterMm,
            lengthM: fieldLengthM,
            c: 150,
          ) *
          christiansenF(perLateral);
      final allowed = 0.2 * operatingHeadM * 0.55;
      lateralFlowM3h = lateralFlow;
      lateralLossM = loss;
      allowedLateralLossM = allowed;
      lateralPipeMm = lateral.diameterMm;
      lateralOk = loss <= allowed;
    }
    return SprinklerResult(
      need: need,
      applicationRateMmH: rate,
      runtimeHoursPerSector: runtime,
      maxSectors: (availableHours / runtime).floor(),
      sectorsOk: sectors * runtime <= availableHours + 1e-9,
      sprinklers: count,
      totalFlowM3h: totalFlow,
      sectorFlowM3h: totalFlow / sectors,
      infiltrationOk: infiltrationMmH == null || rate <= infiltrationMmH,
      columns: hasDims ? columns : null,
      rows: hasDims ? rows : null,
      lateralFlowM3h: lateralFlowM3h,
      lateralPipeMm: lateralPipeMm,
      lateralLossM: lateralLossM,
      allowedLateralLossM: allowedLateralLossM,
      lateralOk: lateralOk,
    );
  }

  // ───────────────────── الري السطحي ─────────────────────

  static SurfaceResult? surface({
    required double areaM2,
    required double etcMmDay,
    required double efficiency,
    required double intervalDays,
    required double streamLps,
    required double availableHours,
  }) {
    if (!_pos(streamLps) || !_pos(availableHours)) return null;
    final need = waterNeed(
      areaM2: areaM2,
      etcMmDay: etcMmDay,
      efficiency: efficiency,
      intervalDays: intervalDays,
    );
    if (need == null) return null;
    final flowM3h = streamLps * 3.6;
    final hours = need.perIrrigationVolumeM3 / flowM3h;
    return SurfaceResult(
      need: need,
      flowM3h: flowM3h,
      irrigationHours: hours,
      ok: hours <= availableHours,
    );
  }

  // ───────────────────── الري المحوري ─────────────────────

  static PivotResult? pivot({
    required double radiusM,
    required double etcMmDay,
    required double efficiency,
    required double intervalDays,
    required double hoursPerRotation,
  }) {
    if (!_pos(radiusM) || !_pos(hoursPerRotation)) return null;
    final area = math.pi * radiusM * radiusM;
    final need = waterNeed(
      areaM2: area,
      etcMmDay: etcMmDay,
      efficiency: efficiency,
      intervalDays: intervalDays,
    );
    if (need == null) return null;
    final flowM3h = need.perIrrigationVolumeM3 / hoursPerRotation;
    return PivotResult(
      need: need,
      areaM2: area,
      flowM3h: flowM3h,
      flowLps: flowM3h / 3.6,
      endTowerSpeedMh: 2 * math.pi * radiusM / hoursPerRotation,
      fitsInterval: hoursPerRotation <= intervalDays * 24,
    );
  }

  // ───────────────────── المضخة ─────────────────────

  static PumpResult? pump({
    required double flowM3h,
    required double staticLiftM,
    required double operatingHeadM,
    required double frictionLossM,
    required double minorLossPct,
    required double equipmentLossM,
    required double pumpEfficiency,
    required double motorEfficiency,
  }) {
    if (!_pos(flowM3h) ||
        !_pos(pumpEfficiency) ||
        pumpEfficiency > 1 ||
        !_pos(motorEfficiency) ||
        motorEfficiency > 1) {
      return null;
    }
    if (staticLiftM < 0 ||
        operatingHeadM < 0 ||
        frictionLossM < 0 ||
        minorLossPct < 0 ||
        equipmentLossM < 0) {
      return null;
    }
    final head =
        staticLiftM +
        operatingHeadM +
        frictionLossM * (1 + minorLossPct / 100) +
        equipmentLossM;
    final hydraulicKw = flowM3h * head / 367.2;
    final shaftKw = hydraulicKw / pumpEfficiency;
    final inputKw = shaftKw / motorEfficiency;
    return PumpResult(
      totalHeadM: head,
      hydraulicKw: hydraulicKw,
      shaftKw: shaftKw,
      motorInputKw: inputKw,
      recommendedMotorKw: shaftKw * 1.15,
      recommendedMotorHp: shaftKw * 1.15 * 1.341,
    );
  }
}

class WaterNeed {
  final double grossDailyMm;
  final double grossPerIrrigationMm;
  final double dailyVolumeM3;
  final double perIrrigationVolumeM3;
  const WaterNeed({
    required this.grossDailyMm,
    required this.grossPerIrrigationMm,
    required this.dailyVolumeM3,
    required this.perIrrigationVolumeM3,
  });
}

class PipeChoice {
  /// القطر الخارجي الاسمي (مم).
  final double diameterMm;

  /// القطر الداخلي التقريبي المستخدم في الحساب (مم).
  final double internalDiameterMm;
  final double velocityMs;
  final double lossM;
  final bool ok;
  const PipeChoice({
    required this.diameterMm,
    required this.internalDiameterMm,
    required this.velocityMs,
    required this.lossM,
    required this.ok,
  });
}

class DripResult {
  final WaterNeed need;
  final double plants;
  final double totalEmitters;
  final double litersPerPlantPerIrrigation;
  final double runtimeHoursPerSector;
  final int concurrentSectors;
  final double runtimeHoursPerBatch;
  final double totalRuntimeHours;
  final int maxSectors;
  final bool sectorsOk;
  final double totalFlowM3h;
  final double sectorFlowM3h;
  final List<double> sectorFlowsM3h;
  final double maxSectorFlowM3h;
  final double designFlowM3h;
  final double lateralFlowM3h;
  final double lateralLossM;
  final double allowedLateralLossM;
  final bool lateralOk;
  final double endEmitterFlowPct;
  final double lateralTotalLengthM;
  final double lateralInternalDiameterMm;
  const DripResult({
    required this.need,
    required this.plants,
    required this.totalEmitters,
    required this.litersPerPlantPerIrrigation,
    required this.runtimeHoursPerSector,
    required this.concurrentSectors,
    required this.runtimeHoursPerBatch,
    required this.totalRuntimeHours,
    required this.maxSectors,
    required this.sectorsOk,
    required this.totalFlowM3h,
    required this.sectorFlowM3h,
    required this.sectorFlowsM3h,
    required this.maxSectorFlowM3h,
    required this.designFlowM3h,
    required this.lateralFlowM3h,
    required this.lateralLossM,
    required this.allowedLateralLossM,
    required this.lateralOk,
    required this.endEmitterFlowPct,
    required this.lateralTotalLengthM,
    required this.lateralInternalDiameterMm,
  });
}

class SprinklerResult {
  final WaterNeed need;
  final double applicationRateMmH;
  final double runtimeHoursPerSector;
  final int maxSectors;
  final bool sectorsOk;
  final int sprinklers;
  final double totalFlowM3h;
  final double sectorFlowM3h;
  final bool infiltrationOk;
  final int? columns;
  final int? rows;
  final double? lateralFlowM3h;
  final double? lateralPipeMm;
  final double? lateralLossM;
  final double? allowedLateralLossM;
  final bool lateralOk;
  const SprinklerResult({
    required this.need,
    required this.applicationRateMmH,
    required this.runtimeHoursPerSector,
    required this.maxSectors,
    required this.sectorsOk,
    required this.sprinklers,
    required this.totalFlowM3h,
    required this.sectorFlowM3h,
    required this.infiltrationOk,
    this.columns,
    this.rows,
    this.lateralFlowM3h,
    this.lateralPipeMm,
    this.lateralLossM,
    this.allowedLateralLossM,
    this.lateralOk = true,
  });
}

class SurfaceResult {
  final WaterNeed need;
  final double flowM3h;
  final double irrigationHours;
  final bool ok;
  const SurfaceResult({
    required this.need,
    required this.flowM3h,
    required this.irrigationHours,
    required this.ok,
  });
}

class PivotResult {
  final WaterNeed need;
  final double areaM2;
  final double flowM3h;
  final double flowLps;
  final double endTowerSpeedMh;
  final bool fitsInterval;
  const PivotResult({
    required this.need,
    required this.areaM2,
    required this.flowM3h,
    required this.flowLps,
    required this.endTowerSpeedMh,
    required this.fitsInterval,
  });
}

class PumpResult {
  final double totalHeadM;
  final double hydraulicKw;
  final double shaftKw;
  final double motorInputKw;
  final double recommendedMotorKw;
  final double recommendedMotorHp;
  const PumpResult({
    required this.totalHeadM,
    required this.hydraulicKw,
    required this.shaftKw,
    required this.motorInputKw,
    required this.recommendedMotorKw,
    required this.recommendedMotorHp,
  });
}

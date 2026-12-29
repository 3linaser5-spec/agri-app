import '../engines/hydraulic_engine.dart';
import '../models/irrigation_design_models.dart';
import '../utils/irrigation_calc.dart';
import 'irrigation_pipe_route_service.dart';

class IrrigationRouteHydraulicResult {
  final String routeId;
  final HydraulicResult hydraulic;
  final double lengthM;

  const IrrigationRouteHydraulicResult({
    required this.routeId,
    required this.hydraulic,
    required this.lengthM,
  });
}

class IrrigationRouteHydraulicsService {
  const IrrigationRouteHydraulicsService();

  /// أقصى رأس متبقي مطلوب عند نهاية المسار (ماء).
  static const double defaultResidualPressureHeadM = 10;

  List<IrrigationRouteHydraulicResult> analyze(
    Iterable<IrrigationPipeRoute> routes,
  ) {
    return List.unmodifiable(routes.map(analyzeRoute));
  }

  IrrigationRouteHydraulicResult analyzeRoute(IrrigationPipeRoute route) {
    final geometry = const IrrigationPipeRouteService().analyze(route);
    final flowLpm = route.designFlowLpm;
    // مسار بدون تصرف صالح ما يوقفش التصدير: يرجع نتيجة صفرية بتحذير واضح.
    if (flowLpm == null || !flowLpm.isFinite || flowLpm <= 0) {
      return IrrigationRouteHydraulicResult(
        routeId: route.id,
        lengthM: geometry.lengthM,
        hydraulic: _zeroFlowResult(),
      );
    }
    // نفس معادلة الحاسبة (هازن-ويليامز) وبالقطر الداخلي للأنبوب.
    final hydraulic = HydraulicEngine.calculate(
      flowM3s: flowLpm / 60000,
      diameterM: IrrigationCalc.internalDiameterMm(route.diameterMm) / 1000,
      lengthM: geometry.lengthM,
      method: HydraulicFrictionMethod.hazenWilliams,
      hazenWilliamsC: IrrigationCalc.hazenWilliamsCForMaterial(route.material),
      residualPressureHeadM: defaultResidualPressureHeadM,
    );
    return IrrigationRouteHydraulicResult(
      routeId: route.id,
      hydraulic: hydraulic,
      lengthM: geometry.lengthM,
    );
  }

  HydraulicResult _zeroFlowResult() {
    const residual = defaultResidualPressureHeadM;
    final residualPa =
        residual * HydraulicEngine.waterDensityKgM3 * HydraulicEngine.gravityMps2;
    return HydraulicResult(
      method: HydraulicFrictionMethod.hazenWilliams,
      velocityMps: 0,
      reynoldsNumber: 0,
      frictionFactor: double.nan,
      pipeFrictionHeadM: 0,
      fittingsHeadM: 0,
      valvesHeadM: 0,
      totalMinorHeadM: 0,
      elevationHeadM: 0,
      residualPressureHeadM: residual,
      residualPressurePa: residualPa,
      totalDynamicHeadM: residual,
      totalDynamicPressurePa: residualPa,
      warnings: const ['missing_or_zero_design_flow'],
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:agri_app/engines/hydraulic_engine.dart';
import 'package:agri_app/models/irrigation_design_models.dart';
import 'package:agri_app/services/irrigation_route_hydraulics_service.dart';

void main() {
  test('calculates route friction loss and total dynamic head', () {
    final route = IrrigationPipeRoute(
      id: 'route-1',
      points: const [
        GeoCoordinate(latitude: 30, longitude: 31),
        GeoCoordinate(latitude: 30, longitude: 31.002),
      ],
      diameterMm: 50,
      material: 'PVC',
      designFlowLpm: 300,
    );
    final result = const IrrigationRouteHydraulicsService().analyzeRoute(route);

    expect(result.lengthM, greaterThan(180));
    expect(result.hydraulic.pipeFrictionHeadM, greaterThan(0));
    expect(result.hydraulic.totalDynamicHeadM, greaterThan(10));
    expect(result.hydraulic.warnings, contains('velocity_above_warning'));
    expect(result.hydraulic.method, HydraulicFrictionMethod.hazenWilliams);
  });

  test('route with zero or missing flow does not throw', () {
    final route = IrrigationPipeRoute(
      id: 'route-zero',
      points: const [
        GeoCoordinate(latitude: 30, longitude: 31),
        GeoCoordinate(latitude: 30, longitude: 31.001),
      ],
      diameterMm: 50,
      material: 'PVC',
      designFlowLpm: 0,
    );
    final result = const IrrigationRouteHydraulicsService().analyzeRoute(route);
    expect(result.hydraulic.velocityMps, 0);
    expect(result.hydraulic.pipeFrictionHeadM, 0);
    expect(result.hydraulic.warnings,
        contains('missing_or_zero_design_flow'));

    final missing = IrrigationPipeRoute(
      id: 'route-missing',
      points: route.points,
      diameterMm: 50,
      material: 'PVC',
    );
    expect(
      const IrrigationRouteHydraulicsService().analyzeRoute(missing).hydraulic.warnings,
      contains('missing_or_zero_design_flow'),
    );
  });
}

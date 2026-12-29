import 'package:agri_app/utils/dxf_import.dart';
import 'package:agri_app/utils/site_plan_dxf.dart';
import 'package:flutter_test/flutter_test.dart';

String _pair(int code, String value) => '$code\n$value\n';

String _lwPolyline({
  required String layer,
  required List<List<double>> points,
  bool closed = false,
  double elevation = 0,
}) {
  final b = StringBuffer();
  b.write(_pair(0, 'LWPOLYLINE'));
  b.write(_pair(8, layer));
  b.write(_pair(90, '${points.length}'));
  b.write(_pair(70, closed ? '1' : '0'));
  if (elevation != 0) b.write(_pair(38, '$elevation'));
  for (final p in points) {
    b.write(_pair(10, '${p[0]}'));
    b.write(_pair(20, '${p[1]}'));
  }
  return b.toString();
}

String _line(String layer, double x1, double y1, double x2, double y2) {
  final b = StringBuffer();
  b.write(_pair(0, 'LINE'));
  b.write(_pair(8, layer));
  b.write(_pair(10, '$x1'));
  b.write(_pair(20, '$y1'));
  b.write(_pair(30, '0'));
  b.write(_pair(11, '$x2'));
  b.write(_pair(21, '$y2'));
  b.write(_pair(31, '0'));
  return b.toString();
}

String _dxf(String entities) {
  final b = StringBuffer();
  b.write(_pair(0, 'SECTION'));
  b.write(_pair(2, 'ENTITIES'));
  b.write(entities);
  b.write(_pair(0, 'ENDSEC'));
  b.write(_pair(0, 'EOF'));
  return b.toString();
}

void main() {
  group('DxfAsciiReader', () {
    test('reads LWPOLYLINE, LINE, CIRCLE, POINT, TEXT and MTEXT', () {
      final content = _dxf(
        _lwPolyline(
          layer: 'BOUNDARY',
          points: [
            [0, 0],
            [120, 0],
            [120, 80],
            [0, 80],
          ],
          closed: true,
        ) +
            _line('CONTOUR', 0, 10, 120, 10) +
            _pair(0, 'CIRCLE') +
            _pair(8, 'WATER_SOURCE') +
            _pair(10, '5') +
            _pair(20, '6') +
            _pair(40, '0.5') +
            _pair(0, 'POINT') +
            _pair(8, 'SPOT') +
            _pair(10, '7') +
            _pair(20, '8') +
            _pair(30, '12.5') +
            _pair(0, 'TEXT') +
            _pair(8, 'LABELS') +
            _pair(10, '10') +
            _pair(20, '20') +
            _pair(40, '1.5') +
            _pair(1, '12.50') +
            _pair(0, 'MTEXT') +
            _pair(8, 'LABELS') +
            _pair(10, '30') +
            _pair(20, '40') +
            _pair(40, '1.5') +
            _pair(3, 'WELL ') +
            _pair(1, r'{\fArial;AREA}'),
      );
      final drawing = DxfAsciiReader.read(content);
      expect(drawing.polylines.length, 2);
      expect(drawing.polylines.first.closed, isTrue);
      expect(drawing.polylines.first.points.length, 4);
      expect(drawing.polylines.last.points.length, 2);
      expect(drawing.circles.single.center.x, 5);
      expect(drawing.circles.single.layer, 'WATER_SOURCE');
      expect(drawing.marks.single.z, 12.5);
      expect(drawing.labels.length, 2);
      expect(drawing.labels.first.text, '12.50');
      expect(drawing.labels.last.text, 'WELL AREA');
    });

    test('rejects binary DXF and non-DXF text', () {
      expect(() => DxfAsciiReader.read('AutoCAD Binary DXF\r\n...'),
          throwsFormatException);
      expect(() => DxfAsciiReader.read('hello world'), throwsFormatException);
      expect(() => DxfAsciiReader.read(''), throwsFormatException);
    });
  });

  group('SurveyDxfImport', () {
    String surveyDxf() => _dxf(
          _lwPolyline(
            layer: 'SITE_BOUNDARY',
            points: [
              [0, 0],
              [120, 0],
              [120, 80],
              [0, 80],
              [0, 0],
            ],
            closed: true,
          ) +
              _lwPolyline(
                layer: 'CONTOUR',
                points: [
                  [0, 10],
                  [120, 10],
                ],
                elevation: 12,
              ) +
              _lwPolyline(
                layer: 'CONTOUR',
                points: [
                  [0, 70],
                  [120, 70],
                ],
                elevation: 10,
              ) +
              _pair(0, 'CIRCLE') +
              _pair(8, 'WATER_SOURCE') +
              _pair(10, '-10') +
              _pair(20, '0') +
              _pair(40, '0.6') +
              _pair(0, 'TEXT') +
              _pair(8, 'POWER_SOURCE') +
              _pair(10, '-10') +
              _pair(20, '5') +
              _pair(40, '1') +
              _pair(1, 'SOLAR PANEL'),
        );

    test('extracts boundary, area, contours, water and power', () {
      final result = SurveyDxfImport.parse(surveyDxf());
      expect(result.hasBoundary, isTrue);
      expect(result.boundary!.length, 4);
      expect(result.areaM2, closeTo(9600, 1e-6));
      expect(result.boundaryLayer, 'SITE_BOUNDARY');
      expect(result.waterSource!.x, -10);
      expect(result.waterSource!.y, 0);
      expect(result.powerSource!.x, -10);
      expect(result.powerSource!.y, 5);
      expect(result.contourCount, 2);
      expect(result.minElevationM, 10);
      expect(result.maxElevationM, 12);

      final grid = result.elevationGrid;
      expect(grid, isNotNull);
      expect(grid!.colCount, greaterThanOrEqualTo(2));
      expect(grid.rowCount, greaterThanOrEqualTo(2));
      expect(grid.minZ, greaterThanOrEqualTo(10 - 1e-6));
      expect(grid.maxZ, lessThanOrEqualTo(12 + 1e-6));
      // المناسيب تقل ناحية الشمال (y الأعلى).
      expect(grid.rows.first.first, lessThan(grid.rows.last.first));
      final slope = SitePlanDxf.slopeStats(
        grid,
        widthM: 120,
        heightM: 80,
      );
      expect(slope.averagePercent, greaterThan(0));
      expect(result.issues, isEmpty);
    });

    test('finds boundary from closed LINE loop and ignores missing levels', () {
      final content = _dxf(
        _line('BOUNDARY', 0, 0, 120, 0) +
            _line('BOUNDARY', 120, 0, 120, 80) +
            _line('BOUNDARY', 120, 80, 0, 80) +
            _line('BOUNDARY', 0, 80, 0, 0),
      );
      final result = SurveyDxfImport.parse(content);
      expect(result.hasBoundary, isTrue);
      expect(result.areaM2, closeTo(9600, 1e-6));
      expect(result.elevationGrid, isNull);
      expect(result.waterSource, isNull);
      expect(result.issues.any((i) => i.contains('مناسيب')), isTrue);
    });

    test('selects the largest closed polyline when no layer hint exists', () {
      final content = _dxf(
        _lwPolyline(
          layer: '0',
          points: [
            [1, 1],
            [2, 1],
            [2, 2],
            [1, 2],
          ],
          closed: true,
        ) +
            _lwPolyline(
              layer: '0',
              points: [
                [0, 0],
                [100, 0],
                [100, 50],
                [0, 50],
              ],
              closed: true,
            ),
      );
      final result = SurveyDxfImport.parse(content);
      expect(result.boundary!.length, 4);
      expect(result.areaM2, closeTo(5000, 1e-6));
    });

    test('builds an elevation grid from contour labels when Z is absent', () {
      final content = _dxf(
        _lwPolyline(
          layer: 'BOUNDARY',
          points: [
            [0, 0],
            [100, 0],
            [100, 60],
            [0, 60],
          ],
          closed: true,
        ) +
            _lwPolyline(
              layer: '0',
              points: [
                [0, 10],
                [100, 10],
              ],
            ) +
            _lwPolyline(
              layer: '0',
              points: [
                [0, 50],
                [100, 50],
              ],
            ) +
            _pair(0, 'TEXT') +
            _pair(8, '0') +
            _pair(10, '50') +
            _pair(20, '10.5') +
            _pair(40, '0.8') +
            _pair(1, '11.0') +
            _pair(0, 'TEXT') +
            _pair(8, '0') +
            _pair(10, '50') +
            _pair(20, '50.5') +
            _pair(40, '0.8') +
            _pair(1, '9.0'),
      );
      final result = SurveyDxfImport.parse(content);
      expect(result.contourCount, 2);
      expect(result.elevationGrid, isNotNull);
      expect(result.minElevationM, 9);
      expect(result.maxElevationM, 11);
      expect(result.elevationGrid!.rows.first.first, lessThan(result.elevationGrid!.rows.last.first));
    });

    test('returns issues when there is no closed boundary', () {
      final content = _dxf(
        _lwPolyline(
          layer: 'CONTOUR',
          points: [
            [0, 10],
            [100, 10],
          ],
          elevation: 10,
        ),
      );
      final result = SurveyDxfImport.parse(content);
      expect(result.hasBoundary, isFalse);
      expect(result.areaM2, 0);
      expect(result.issues.first, contains('حدود'));
    });
  });
}

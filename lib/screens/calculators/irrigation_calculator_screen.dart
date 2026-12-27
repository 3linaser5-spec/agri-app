import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/irrigation_agronomy_catalog.dart';
import '../../models/irrigation_bom_models.dart';
import '../../services/irrigation_bom_service.dart';
import '../../services/irrigation_planner_service.dart'
    show IrrigationGrowthStage, IrrigationGrowthStageLabel;
import '../../utils/dxf_export.dart';
import '../../utils/dxf_3d_export.dart';
import '../../utils/irrigation_calc.dart';
import '../../utils/irrigation_field_geometry.dart';
import '../../utils/number_utils.dart';
import 'irrigation_bom_screen.dart';
import 'irrigation_calculator_widgets.dart';

const _blue = Color(0xFF0284C7);

String _fmt(double v, [int digits = 2]) {
  if (!v.isFinite) return '-';
  var s = v.toStringAsFixed(digits);
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return s;
}

/// حاسبة تصميم شبكات الري: تنقيط، رش، سطحي، محوري.
class IrrigationCalculatorScreen extends StatefulWidget {
  const IrrigationCalculatorScreen({super.key});

  @override
  State<IrrigationCalculatorScreen> createState() =>
      _IrrigationCalculatorScreenState();
}

class _IrrigationCalculatorScreenState
    extends State<IrrigationCalculatorScreen> {
  static const _defaults = <String, String>{
    'area': '1',
    'eto': '5',
    'kc': '0.8',
    'eff': '90',
    'interval': '1',
    'hours': '12',
    'rowSp': '1',
    'plantSp': '0.5',
    'emitters': '1',
    'emitterLph': '4',
    'sectors': '1',
    'parallelSectors': '1',
    'latLen': '50',
    'plots': '',
    'zones': '',
    'head': '10',
    'spr': '1.2',
    'sAlong': '12',
    'sAcross': '12',
    'stream': '20',
    'furrow': '0.75',
    'aspect': '1.5',
    'rootDepth': '1',
    'radius': '400',
    'rotation': '40',
    'mainLen': '200',
    'groundZ': '0',
    'pumpZ': '0',
    'lift': '10',
    'equip': '5',
    'minor': '10',
    'pumpEff': '65',
    'motorEff': '90',
  };

  static const _labels = <String, String>{
    'area': 'المساحة',
    'eto': 'البخر-نتح المرجعي ETo',
    'kc': 'معامل المحصول Kc',
    'eff': 'كفاءة الري',
    'interval': 'عدد الأيام بين الريات',
    'hours': 'ساعات التشغيل المتاحة يوميًا',
    'rowSp': 'المسافة بين الخطوط',
    'plantSp': 'المسافة بين النباتات',
    'emitters': 'عدد النقاطات للنبات',
    'emitterLph': 'تصرف النقاط',
    'sectors': 'عدد القطاعات',
    'parallelSectors': 'عدد القطاعات المتزامنة',
    'zones': 'حدود مناطق الري',
    'latLen': 'طول الخط الفرعي',
    'head': 'ضغط التشغيل',
    'spr': 'تصرف الرشاش',
    'sAlong': 'المسافة بين الرشاشات',
    'sAcross': 'المسافة بين الخطوط',
    'stream': 'تصرف المجرى',
    'furrow': 'المسافة بين الخطوط (الأتلام)',
    'aspect': 'نسبة طول/عرض الحقل',
    'rootDepth': 'عمق الجذور',
    'radius': 'نصف قطر البيفوت',
    'rotation': 'زمن الدورة الكاملة',
    'mainLen': 'بعد المضخة عن الحقل',
    'groundZ': 'منسوب الأرض',
    'pumpZ': 'منسوب المضخة',
    'lift': 'الارتفاع الاستاتيكي',
    'equip': 'فاقد الفلاتر والتركيبات',
    'minor': 'نسبة الفواقد الثانوية',
    'pumpEff': 'كفاءة المضخة',
    'motorEff': 'كفاءة المحرك',
  };

  /// مساحات سريعة تُعرض كأزرار لتفادي كتابة الأرقام الكبيرة يدويًا.
  static const _areaPresetValues = <double>[1, 5, 10, 25, 50, 100, 500, 1000];

  IrrigationType _type = IrrigationType.drip;
  AreaUnit _unit = AreaUnit.feddan;
  double _lateralDia = 16;
  CropProfile? _crop;
  SoilProfile? _soil;
  IrrigationGrowthStage _stage = IrrigationGrowthStage.midSeason;
  final Map<String, TextEditingController> _c = {};
  List<IrrigationResultLine> _results = const [];
  IrrigationBom? _bom;
  String? _dxf;
  String? _dxf3d;
  bool _isExporting = false;

  TextEditingController _ctrl(String key) => _c.putIfAbsent(
    key,
    () => TextEditingController(text: _defaults[key] ?? ''),
  );

  double _v(String key) => NumberUtils.tryParseDouble(_ctrl(key).text) ?? 0;

  String _numText(double v) {
    if (!v.isFinite) return '';
    var s = v.toStringAsFixed(2);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return s;
  }

  String get _unitLabel => switch (_unit) {
    AreaUnit.feddan => 'فدان',
    AreaUnit.hectare => 'هكتار',
    AreaUnit.squareMeter => 'متر مربع',
  };

  /// هل اختار المستخدم «محصول آخر» ليكتب معاملاته بنفسه؟
  bool get _isManualCrop => _crop?.isManual ?? false;

  /// أقصى فترة عملية بين الريات حسب نظام الري، حتى لو التربة تتحمل أكثر.
  double get _maxIntervalForType => switch (_type) {
    IrrigationType.drip => 3,
    IrrigationType.sprinkler => 7,
    IrrigationType.pivot => 7,
    IrrigationType.surface => 14,
  };

  /// الفترة المقترحة بين الريات من مخزون مياه التربة وعمق جذور المحصول،
  /// مقيّدة بحد عملي مناسب لنظام الري المختار.
  double? get _suggestedInterval {
    final crop = _crop;
    final soil = _soil;
    if (crop == null || soil == null) return null;
    final etc = IrrigationCalc.etc(_v('eto'), _v('kc'));
    final eff = _v('eff') / 100;
    if (etc == null) return null;
    final days = IrrigationAgronomy.intervalDaysForRootDepth(
      rootDepthM: crop.isManual ? _v('rootDepth') : crop.rootDepthM,
      soil: soil,
      etcMmDay: etc,
      efficiency: eff,
    );
    if (days == null) return null;
    return days > _maxIntervalForType ? _maxIntervalForType : days;
  }

  /// قطع الأرض اللي كتبها المستخدم للتنقيط (اختياري).
  List<FieldPlot>? get _plots {
    if (_type != IrrigationType.drip) return null;
    try {
      return IrrigationDxf.parsePlots(_ctrl('plots').text);
    } on FormatException {
      return null;
    }
  }

  List<IrrigationZone>? get _zones {
    if (_type != IrrigationType.drip) return null;
    try {
      return parseIrrigationZones(_ctrl('zones').text);
    } on FormatException {
      return null;
    }
  }

  DripFieldLayout? get _dripFieldLayout {
    final zones = _zones;
    if (zones == null) return null;
    try {
      return DripFieldLayout.fromZones(
        zones: zones,
        rowSpacingM: _v('rowSp'),
        plantSpacingM: _v('plantSp'),
      );
    } on ArgumentError {
      return null;
    }
  }

  /// مساحة القطع بالمتر المربع، أو null لو المستخدم مكتبش أبعاد قطع.
  double? get _plotsAreaM2 {
    final plots = _plots;
    if (plots == null) return null;
    return plots.fold<double>(0, (sum, p) => sum + p.widthM * p.lengthM);
  }

  double? get _zonesAreaM2 {
    final zones = _zones;
    if (zones == null) return null;
    return zones.fold<double>(0, (sum, zone) => sum + zone.areaM2);
  }

  /// طول الخط الفرعي: أطول قطعة لو فيه أبعاد قطع، وإلا حقل «طول الخط».
  double get _lateralLengthM {
    final layout = _dripFieldLayout;
    if (layout != null) return layout.maxLateralLengthM;
    final plots = _plots;
    if (plots == null) return _v('latLen');
    var longest = plots.first.lengthM;
    for (final p in plots) {
      if (p.lengthM > longest) longest = p.lengthM;
    }
    return longest;
  }

  /// المساحة الفعلية التي سيتم تصميمها (البيفوت تُحسب من نصف القطر).
  double get _designAreaM2 => _type == IrrigationType.pivot
      ? 3.141592653589793 * _v('radius') * _v('radius')
      : _zonesAreaM2 ??
            _plotsAreaM2 ??
            IrrigationCalc.areaToM2(_v('area'), _unit);

  ({double maximumM, double totalM})? _subMainLengths(
    DripFieldLayout? layout,
    int sectors,
  ) {
    if (layout == null) return null;
    final groups = layout.sectorGroups(sectors);
    var maximumM = 0.0;
    var totalM = 0.0;
    for (final group in groups) {
      final byZone = <int, List<double>>{};
      for (final lateral in group) {
        byZone
            .putIfAbsent(lateral.zoneIndex, () => <double>[])
            .add(lateral.rowX);
      }
      var sectorLengthM = 0.0;
      for (final positions in byZone.values) {
        positions.sort();
        final span = positions.last - positions.first;
        sectorLengthM += span > layout.rowSpacingM ? span : layout.rowSpacingM;
      }
      if (sectorLengthM > maximumM) maximumM = sectorLengthM;
      totalM += sectorLengthM;
    }
    return (maximumM: maximumM, totalM: totalM);
  }

  /// ميزانية الفقد الافتراضية المعلنة للتنقيط: 20% من ضغط التشغيل إجمالًا؛
  /// 55% منها للخطوط الجانبية، والباقي للرئيسي والسبماين موزع حسب الطول.
  ({
    double totalM,
    double mainM,
    double subMainM,
    double subMainLengthM,
    double subMainTotalLengthM,
  })?
  get _dripLossBudget {
    if (_type != IrrigationType.drip) return null;
    final mainLengthM = _v('mainLen');
    final lateralLengthM = _lateralLengthM;
    final sectors = _v('sectors');
    final headM = _v('head');
    final areaM2 =
        _zonesAreaM2 ??
        _plotsAreaM2 ??
        IrrigationCalc.areaToM2(_v('area'), _unit);
    if (!mainLengthM.isFinite ||
        mainLengthM <= 0 ||
        !lateralLengthM.isFinite ||
        lateralLengthM <= 0 ||
        !sectors.isFinite ||
        sectors < 1 ||
        !headM.isFinite ||
        headM <= 0 ||
        !areaM2.isFinite ||
        areaM2 <= 0) {
      return null;
    }
    final sectorCount = sectors.round();
    final lengths = _subMainLengths(_dripFieldLayout, sectorCount);
    final subMainLengthM =
        lengths?.maximumM ?? areaM2 / lateralLengthM / sectors;
    final subMainTotalLengthM = lengths?.totalM ?? subMainLengthM * sectors;
    final totalM = 0.20 * headM;
    final mainAndSubMainM = totalM * 0.45;
    final combinedLength = mainLengthM + subMainLengthM;
    return (
      totalM: totalM,
      mainM: mainAndSubMainM * mainLengthM / combinedLength,
      subMainM: mainAndSubMainM * subMainLengthM / combinedLength,
      subMainLengthM: subMainLengthM,
      subMainTotalLengthM: subMainTotalLengthM,
    );
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _needsPump => _type != IrrigationType.surface;

  List<String> get _requiredKeys => [
    'eto',
    'kc',
    'eff',
    'interval',
    'mainLen',
    'groundZ',
    'pumpZ',
    if (_type != IrrigationType.pivot) 'area',
    if (_type == IrrigationType.drip) ...[
      'hours',
      'rowSp',
      'plantSp',
      'emitters',
      'emitterLph',
      'sectors',
      'parallelSectors',
      'latLen',
      'head',
    ],
    if (_type == IrrigationType.sprinkler) ...[
      'hours',
      'spr',
      'sAlong',
      'sAcross',
      'sectors',
      'head',
      'aspect',
    ],
    if (_type == IrrigationType.surface) ...[
      'hours',
      'stream',
      'furrow',
      'aspect',
    ],
    if (_type == IrrigationType.pivot) ...['radius', 'rotation', 'head'],
    if (_needsPump) ...['lift', 'equip', 'minor', 'pumpEff', 'motorEff'],
  ];

  void _selectType(IrrigationType t) {
    const eff = {
      IrrigationType.drip: '90',
      IrrigationType.sprinkler: '75',
      IrrigationType.surface: '60',
      IrrigationType.pivot: '85',
    };
    const interval = {
      IrrigationType.drip: '1',
      IrrigationType.sprinkler: '3',
      IrrigationType.surface: '7',
      IrrigationType.pivot: '2',
    };
    const head = {
      IrrigationType.drip: '10',
      IrrigationType.sprinkler: '30',
      IrrigationType.surface: '0',
      IrrigationType.pivot: '30',
    };
    setState(() {
      _type = t;
      _ctrl('eff').text = eff[t]!;
      _ctrl('interval').text = interval[t]!;
      _ctrl('head').text = head[t]!;
      if (_crop != null) _applyCropSpacing(_crop!);
      _applySuggestedInterval();
      _results = const [];
      _bom = null;
      _dxf = null;
      _dxf3d = null;
    });
  }

  // ───────────────────── المحصول والتربة ─────────────────────
  void _selectCrop(CropProfile? crop) {
    if (crop == null) return;
    setState(() {
      _crop = crop;
      _ctrl('kc').text = _numText(crop.kcFor(_stage));
      if (crop.isManual) _ctrl('rootDepth').text = _numText(crop.rootDepthM);
      _applyCropSpacing(crop);
      _applySuggestedInterval();
      _results = const [];
      _bom = null;
    });
  }

  void _selectStage(IrrigationGrowthStage? stage) {
    if (stage == null) return;
    setState(() {
      _stage = stage;
      final crop = _crop;
      // للمحصول اليدوي نحترم قيمة Kc التي كتبها المستخدم.
      if (crop != null && !crop.isManual) {
        _ctrl('kc').text = _numText(crop.kcFor(stage));
      }
      _applySuggestedInterval();
      _results = const [];
    });
  }

  void _selectSoil(SoilProfile? soil) {
    if (soil == null) return;
    setState(() {
      _soil = soil;
      _ctrl('infil').text = _numText(soil.infiltrationMmH);
      _applySuggestedInterval();
      _results = const [];
      _bom = null;
    });
  }

  /// يملأ مسافات الزراعة وعدد النقاطات من بيانات المحصول (للتنقيط فقط).
  void _applyCropSpacing(CropProfile crop) {
    if (_type != IrrigationType.drip) return;
    _ctrl('rowSp').text = _numText(crop.rowSpacingM);
    _ctrl('plantSp').text = _numText(crop.plantSpacingM);
    _ctrl('emitters').text = '${crop.emittersPerPlant}';
  }

  void _applySuggestedInterval() {
    final days = _suggestedInterval;
    if (days != null) _ctrl('interval').text = _numText(days);
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red));
  }

  // ───────────────────── الحساب ─────────────────────
  void _calculate() {
    FocusScope.of(context).unfocus();
    setState(() {
      _results = const [];
      _bom = null;
      _dxf = null;
      _dxf3d = null;
    });
    // أبعاد القطع (اختياري للتنقيط): لو موجودة بتحدد شكل الحقل والمساحة.
    List<FieldPlot>? plots;
    List<IrrigationZone>? zones;
    if (_type == IrrigationType.drip && _ctrl('plots').text.trim().isNotEmpty) {
      try {
        plots = IrrigationDxf.parsePlots(_ctrl('plots').text);
      } on FormatException catch (e) {
        _snack(e.message);
        return;
      }
    }
    if (_type == IrrigationType.drip && _ctrl('zones').text.trim().isNotEmpty) {
      if (plots != null) {
        _snack('استخدم أبعاد المستطيلات أو إحداثيات المضلعات، مش الاتنين معًا');
        return;
      }
      try {
        zones = parseIrrigationZones(_ctrl('zones').text);
      } on FormatException catch (e) {
        _snack(e.message);
        return;
      }
    }
    final missing = _requiredKeys
        .where(
          (k) =>
              !((k == 'area' || k == 'latLen') &&
                  (plots != null || zones != null)) &&
              NumberUtils.tryParseDouble(_ctrl(k).text) == null,
        )
        .map((k) => _labels[k] ?? k)
        .toList();
    if (missing.isNotEmpty) {
      _snack('ادخل قيمة صالحة لـ: ${missing.take(4).join('، ')}');
      return;
    }

    DripFieldLayout? fieldLayout;
    if (zones != null) {
      try {
        fieldLayout = DripFieldLayout.fromZones(
          zones: zones,
          rowSpacingM: _v('rowSp'),
          plantSpacingM: _v('plantSp'),
        );
      } on ArgumentError catch (e) {
        _snack('تعذر إنشاء صفوف الري: ${e.message}');
        return;
      }
      if (fieldLayout.laterals.length < _v('sectors').round()) {
        _snack(
          'عدد القطاعات أكبر من عدد خطوط التنقيط الفعلية (${fieldLayout.laterals.length})',
        );
        return;
      }
    }

    if (_type != IrrigationType.pivot &&
        plots == null &&
        zones == null &&
        (!_v('area').isFinite || _v('area') <= 0)) {
      _snack('المساحة لازم تكون أكبر من صفر');
      return;
    }
    if (!IrrigationAgronomy.isAreaSupported(_designAreaM2)) {
      _snack(
        'أقصى مساحة تدعمها الحاسبة ${IrrigationAgronomy.maxAreaLabel(_unitLabel)} — قسّم الأرض على أكثر من تصميم',
      );
      return;
    }
    if (_isManualCrop && _v('rootDepth') <= 0) {
      _snack('عمق الجذور لازم يكون أكبر من صفر');
      return;
    }
    if (!_v('mainLen').isFinite || _v('mainLen') <= 0) {
      _snack('المسافة من المضخة إلى الحقل لازم تكون أكبر من صفر');
      return;
    }
    if (!_v('groundZ').isFinite || !_v('pumpZ').isFinite) {
      _snack('مناسيب الأرض والمضخة لازم تكون أرقامًا محدودة');
      return;
    }

    final integerKeys = <String>[
      if (_type == IrrigationType.drip || _type == IrrigationType.sprinkler)
        'sectors',
      if (_type == IrrigationType.drip) 'emitters',
      if (_type == IrrigationType.drip) 'parallelSectors',
    ];
    for (final key in integerKeys) {
      final value = _v(key);
      if (!value.isFinite || value < 1 || value != value.truncateToDouble()) {
        _snack('${_labels[key] ?? key} لازم يكون عددًا صحيحًا أكبر من صفر');
        return;
      }
    }
    if (_type == IrrigationType.drip && _v('parallelSectors') > _v('sectors')) {
      _snack('عدد القطاعات المتزامنة ما ينفعش يكون أكبر من إجمالي القطاعات');
      return;
    }
    if (_type == IrrigationType.sprinkler || _type == IrrigationType.surface) {
      final aspect = _v('aspect');
      if (!aspect.isFinite || aspect <= 0) {
        _snack('نسبة طول/عرض الحقل لازم تكون أكبر من صفر');
        return;
      }
    }

    final etc = IrrigationCalc.etc(_v('eto'), _v('kc'));
    final eff = _v('eff') / 100;
    final interval = _v('interval');
    if (etc == null) {
      _snack('ETo و Kc لازم يكونوا أكبر من صفر');
      return;
    }

    final lines = <IrrigationResultLine>[];
    final crop = _crop;
    final soil = _soil;
    if (crop != null || soil != null) {
      lines.add(const IrrigationResultLine.section('المحصول والتربة'));
      if (crop != null) {
        lines.add(
          IrrigationResultLine.row(
            'المحصول',
            '${crop.nameAr} — ${_stage.label}',
          ),
        );
        lines.add(IrrigationResultLine.row('معامل المحصول Kc', _fmt(_v('kc'))));
      }
      if (soil != null) {
        lines.add(
          IrrigationResultLine.row(
            'نوع التربة',
            '${soil.nameAr} — تسرب ${_fmt(soil.infiltrationMmH, 0)} مم/ساعة',
          ),
        );
      }
      final suggested = _suggestedInterval;
      if (suggested != null) {
        lines.add(
          IrrigationResultLine.row(
            'الفترة المقترحة بين الريات',
            '${_fmt(suggested, 1)} يوم',
          ),
        );
      }
    }

    String? invalid;
    double? designFlow;
    DripResult? dripResult;
    SprinklerResult? sprinklerResult;
    SurfaceResult? surfaceResult;
    PivotResult? pivotResult;
    PipeChoice? mainPipe;
    PumpResult? pumpResult;
    var dripSubMainLossM = 0.0;
    switch (_type) {
      case IrrigationType.drip:
        {
          final area =
              fieldLayout?.areaM2 ??
              _plotsAreaM2 ??
              IrrigationCalc.areaToM2(_v('area'), _unit);
          final sectors = _v('sectors').round();
          final r = IrrigationCalc.drip(
            areaM2: area,
            rowSpacingM: _v('rowSp'),
            plantSpacingM: _v('plantSp'),
            emittersPerPlant: _v('emitters').round(),
            emitterLph: _v('emitterLph'),
            etcMmDay: etc,
            efficiency: eff,
            intervalDays: interval,
            availableHours: _v('hours'),
            sectors: sectors,
            concurrentSectors: _v('parallelSectors').round(),
            lateralLengthM: _lateralLengthM,
            lateralDiameterMm: _lateralDia,
            operatingHeadM: _v('head'),
            fieldLayout: fieldLayout,
          );
          if (r == null) {
            invalid = 'تأكد إن كل القيم أكبر من صفر والكفاءة بين 1 و100%';
            break;
          }
          _needLines(lines, r.need);
          if (fieldLayout != null) {
            lines.add(
              IrrigationResultLine.row(
                'مناطق الري',
                '${fieldLayout.zones.length} منطقة — ${_fmt(fieldLayout.areaM2 / 4200)} فدان — ${fieldLayout.laterals.length} خط فعلي',
              ),
            );
            lines.add(
              IrrigationResultLine.row(
                'مقاطع الخطوط داخل الحدود',
                '${fieldLayout.laterals.length} مقطع فعلي — إجمالي ${_fmt(fieldLayout.totalLateralLengthM)} م — أطول مقطع ${_fmt(fieldLayout.maxLateralLengthM)} م',
              ),
            );
          } else if (plots != null) {
            final plotsArea = plots.fold<double>(
              0,
              (sum, p) => sum + p.widthM * p.lengthM,
            );
            lines.add(
              IrrigationResultLine.row(
                'أبعاد القطع',
                '${plots.length} قطعة — ${_fmt(plotsArea / 4200)} فدان',
              ),
            );
          } else {
            final widthEstimate =
                IrrigationCalc.areaToM2(_v('area'), _unit) / _lateralLengthM;
            lines.add(
              IrrigationResultLine.warn(
                'عرض الحقل في المخطط تقديري',
                '${_fmt(widthEstimate)} م = المساحة ÷ طول الخط. اكتب أبعاد القطع الفعلية للحصول على شكل واقعي.',
              ),
            );
          }
          lines
            ..add(const IrrigationResultLine.section('تصميم التنقيط'))
            ..add(IrrigationResultLine.row('عدد النباتات', _fmt(r.plants, 0)))
            ..add(
              IrrigationResultLine.row(
                'عدد النقاطات',
                _fmt(r.totalEmitters, 0),
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'لتر/نبات/ريّة',
                _fmt(r.litersPerPlantPerIrrigation),
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'زمن التشغيل لكل قطاع',
                '${_fmt(r.runtimeHoursPerSector)} ساعة',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'تصرف الشبكة كلها',
                '${_fmt(r.totalFlowM3h)} م³/ساعة',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'متوسط تصرف القطاع',
                '${_fmt(r.sectorFlowM3h)} م³/ساعة (${_fmt(r.sectorFlowM3h / 3.6)} لتر/ث)',
              ),
            );
          if (r.sectorFlowsM3h.isNotEmpty) {
            lines.add(
              IrrigationResultLine.row(
                'مدى تصرف القطاعات',
                '${_fmt(r.sectorFlowsM3h.reduce((a, b) => a < b ? a : b), 3)}–${_fmt(r.maxSectorFlowM3h, 3)} م³/ساعة',
              ),
            );
          }
          if (r.sectorsOk) {
            lines.add(
              IrrigationResultLine.ok(
                'القطاعات',
                'تكفي (الحد الأقصى ${r.maxSectors})',
              ),
            );
          } else {
            lines.add(
              IrrigationResultLine.warn(
                'القطاعات',
                'الوقت لا يكفي: أقصى عدد قطاعات ${r.maxSectors}، زوّد الساعات أو قلّل القطاعات',
              ),
            );
          }
          lines
            ..add(const IrrigationResultLine.section('الخطوط الفرعية'))
            ..add(
              IrrigationResultLine.row(
                'تصرف الخط',
                '${_fmt(r.lateralFlowM3h, 3)} م³/ساعة',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'تصرف آخر نقاط',
                '${_fmt(r.endEmitterFlowPct, 1)}%',
              ),
            );
          if (r.lateralOk) {
            lines.add(
              IrrigationResultLine.ok(
                'فاقد الضغط في الخط',
                '${_fmt(r.lateralLossM)} م (المسموح ${_fmt(r.allowedLateralLossM)})',
              ),
            );
          } else {
            lines.add(
              IrrigationResultLine.warn(
                'فاقد الضغط في الخط',
                '${_fmt(r.lateralLossM)} م أكبر من المسموح ${_fmt(r.allowedLateralLossM)} - قصّر الخط أو كبّر القطر',
              ),
            );
          }
          lines
            ..add(
              IrrigationResultLine.row(
                'القطاعات المتزامنة',
                '${r.concurrentSectors} من أصل $sectors',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'زمن ري جميع القطاعات',
                '${_fmt(r.totalRuntimeHours)} ساعة (${_fmt(r.runtimeHoursPerBatch)} ساعة لكل دفعة)',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'تصرف التصميم للرئيسي والمضخة',
                '${_fmt(r.designFlowM3h)} م³/ساعة',
              ),
            );
          designFlow = r.designFlowM3h;
          dripResult = r;
        }
        break;
      case IrrigationType.sprinkler:
        {
          final area = IrrigationCalc.areaToM2(_v('area'), _unit);
          final infil = NumberUtils.tryParseDouble(_ctrl('infil').text);
          final r = IrrigationCalc.sprinkler(
            areaM2: area,
            sprinklerM3h: _v('spr'),
            spacingAlongM: _v('sAlong'),
            spacingAcrossM: _v('sAcross'),
            etcMmDay: etc,
            efficiency: eff,
            intervalDays: interval,
            availableHours: _v('hours'),
            sectors: _v('sectors').round(),
            infiltrationMmH: infil,
          );
          if (r == null) {
            invalid = 'تأكد إن كل القيم أكبر من صفر والكفاءة بين 1 و100%';
            break;
          }
          _needLines(lines, r.need);
          lines
            ..add(const IrrigationResultLine.section('تصميم الرش'))
            ..add(
              IrrigationResultLine.row(
                'معدل الإضافة',
                '${_fmt(r.applicationRateMmH)} مم/ساعة',
              ),
            )
            ..add(IrrigationResultLine.row('عدد الرشاشات', '${r.sprinklers}'))
            ..add(
              IrrigationResultLine.row(
                'زمن التشغيل لكل قطاع',
                '${_fmt(r.runtimeHoursPerSector)} ساعة',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'تصرف الشبكة كلها',
                '${_fmt(r.totalFlowM3h)} م³/ساعة',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'تصرف القطاع',
                '${_fmt(r.sectorFlowM3h)} م³/ساعة (${_fmt(r.sectorFlowM3h / 3.6)} لتر/ث)',
              ),
            );
          if (r.sectorsOk) {
            lines.add(
              IrrigationResultLine.ok(
                'القطاعات',
                'تكفي (الحد الأقصى ${r.maxSectors})',
              ),
            );
          } else {
            lines.add(
              IrrigationResultLine.warn(
                'القطاعات',
                'الوقت لا يكفي: أقصى عدد قطاعات ${r.maxSectors}',
              ),
            );
          }
          if (infil != null) {
            lines.add(
              r.infiltrationOk
                  ? const IrrigationResultLine.ok(
                      'معدل الإضافة مقابل التسرب',
                      'مناسب',
                    )
                  : const IrrigationResultLine.warn(
                      'معدل الإضافة مقابل التسرب',
                      'أعلى من معدل تسرب التربة - هيحصل جريان سطحي',
                    ),
            );
          }
          designFlow = r.sectorFlowM3h;
          sprinklerResult = r;
        }
        break;
      case IrrigationType.surface:
        {
          final area = IrrigationCalc.areaToM2(_v('area'), _unit);
          final r = IrrigationCalc.surface(
            areaM2: area,
            etcMmDay: etc,
            efficiency: eff,
            intervalDays: interval,
            streamLps: _v('stream'),
            availableHours: _v('hours'),
          );
          if (r == null) {
            invalid = 'تأكد إن كل القيم أكبر من صفر والكفاءة بين 1 و100%';
            break;
          }
          _needLines(lines, r.need);
          lines
            ..add(const IrrigationResultLine.section('الري السطحي'))
            ..add(
              IrrigationResultLine.row(
                'تصرف المجرى',
                '${_fmt(r.flowM3h)} م³/ساعة',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'زمن الري للمساحة',
                '${_fmt(r.irrigationHours)} ساعة',
              ),
            );
          lines.add(
            r.ok
                ? const IrrigationResultLine.ok(
                    'الوقت',
                    'يكفي في الساعات المتاحة',
                  )
                : const IrrigationResultLine.warn(
                    'الوقت',
                    'أكبر من الساعات المتاحة - زوّد التصرف أو قسّم الحقل',
                  ),
          );
          surfaceResult = r;
        }
        break;
      case IrrigationType.pivot:
        {
          final r = IrrigationCalc.pivot(
            radiusM: _v('radius'),
            etcMmDay: etc,
            efficiency: eff,
            intervalDays: interval,
            hoursPerRotation: _v('rotation'),
          );
          if (r == null) {
            invalid = 'تأكد إن كل القيم أكبر من صفر والكفاءة بين 1 و100%';
            break;
          }
          _needLines(lines, r.need);
          lines
            ..add(const IrrigationResultLine.section('الري المحوري'))
            ..add(
              IrrigationResultLine.row(
                'المساحة المغطاة',
                '${_fmt(r.areaM2 / IrrigationCalc.feddanM2)} فدان (${_fmt(r.areaM2, 0)} م²)',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'تصرف البيفوت',
                '${_fmt(r.flowM3h)} م³/ساعة (${_fmt(r.flowLps)} لتر/ث)',
              ),
            )
            ..add(
              IrrigationResultLine.row(
                'سرعة آخر برج',
                '${_fmt(r.endTowerSpeedMh)} م/ساعة',
              ),
            );
          lines.add(
            r.fitsInterval
                ? const IrrigationResultLine.ok(
                    'الدورة',
                    'بتخلص قبل موعد الريّة اللي بعدها',
                  )
                : const IrrigationResultLine.warn(
                    'الدورة',
                    'زمن الدورة أطول من الفترة بين الريات',
                  ),
          );
          designFlow = r.flowM3h;
          pivotResult = r;
        }
        break;
    }

    if (invalid != null) {
      _snack(invalid);
      return;
    }

    // الماسورة الرئيسية والمضخة
    if (_needsPump && designFlow != null) {
      final mainLen = _v('mainLen');
      final dripBudget = _dripLossBudget;
      final pipe = IrrigationCalc.pickDiameter(
        flowM3h: designFlow,
        lengthM: mainLen > 0 ? mainLen : 1,
        maxLossM: dripBudget?.mainM,
      );
      mainPipe = pipe;
      lines.add(const IrrigationResultLine.section('الماسورة الرئيسية'));
      if (pipe.ok) {
        lines.add(
          IrrigationResultLine.ok(
            'القطر المقترح',
            '${_fmt(pipe.diameterMm, 0)} مم',
          ),
        );
      } else {
        lines.add(
          IrrigationResultLine.warn(
            'لا يوجد قطر رئيسي يحقق الحدود',
            'أكبر قطر مختبر ${_fmt(pipe.diameterMm, 0)} مم: السرعة ${_fmt(pipe.velocityMs)} م/ث، والفقد ${_fmt(pipe.lossM)} م${dripBudget == null ? '' : ' مقابل ${_fmt(dripBudget.mainM)} م مسموح'}. لا تعتمد هذا القطر للتنفيذ؛ كبّر المواسير أو قسّم التدفق.',
          ),
        );
      }
      lines
        ..add(
          IrrigationResultLine.row('السرعة', '${_fmt(pipe.velocityMs)} م/ث'),
        )
        ..add(
          IrrigationResultLine.row('فاقد الاحتكاك', '${_fmt(pipe.lossM)} م'),
        );
      lines.add(
        IrrigationResultLine.row(
          'طول الماسورة الرئيسية',
          '${_fmt(mainLen, 0)} م',
        ),
      );
      if (dripBudget != null) {
        lines.add(
          IrrigationResultLine.row(
            'ميزانية فاقد الرئيسي',
            '${_fmt(dripBudget.mainM)} م (من أصل ${_fmt(dripBudget.totalM)} م للشبكة)',
          ),
        );
        lines.add(
          IrrigationResultLine.row(
            'أساس اختيار الأقطار',
            'سرعة قصوى 1.5 م/ث؛ فاقد كلي 20% من ضغط التشغيل: 11% للخطوط الجانبية و9% للرئيسي والسبماين موزعة حسب الطول',
          ),
        );
      }

      if (dripResult != null) {
        final subMainLengthM =
            dripBudget?.subMainLengthM ??
            (_designAreaM2 / _lateralLengthM / _v('sectors'));
        final subMain = IrrigationCalc.pickDiameter(
          flowM3h: dripResult.maxSectorFlowM3h,
          lengthM: subMainLengthM,
          maxLossM: dripBudget?.subMainM,
        );
        dripSubMainLossM = subMain.lossM;
        if (subMain.ok) {
          lines.add(
            IrrigationResultLine.ok(
              'قطر الموزع/السبماين',
              '${_fmt(subMain.diameterMm, 0)} مم',
            ),
          );
        } else {
          lines.add(
            IrrigationResultLine.warn(
              'لا يوجد قطر سبماين يحقق الحدود',
              'أكبر قطر مختبر ${_fmt(subMain.diameterMm, 0)} مم: السرعة ${_fmt(subMain.velocityMs)} م/ث، والفقد ${_fmt(subMain.lossM)} م${dripBudget == null ? '' : ' مقابل ${_fmt(dripBudget.subMainM)} م مسموح'}. لا تعتمد القطر للتنفيذ.',
            ),
          );
        }
        lines
          ..add(
            IrrigationResultLine.row(
              'طول الموزع/السبماين للقطاع',
              '${_fmt(subMainLengthM)} م',
            ),
          )
          ..add(
            IrrigationResultLine.row(
              'فاقد الموزع/السبماين',
              '${_fmt(dripSubMainLossM)} م',
            ),
          )
          ..add(
            IrrigationResultLine.row(
              'سرعة الموزع/السبماين',
              '${_fmt(subMain.velocityMs)} م/ث',
            ),
          );
      }

      final lateralLossM = dripResult?.lateralLossM ?? 0;
      final totalFrictionLossM = pipe.lossM + dripSubMainLossM + lateralLossM;
      if (dripResult != null) {
        lines
          ..add(
            IrrigationResultLine.row(
              'إجمالي فاقد الاحتكاك (رئيسي + سبماين + خط جانبي)',
              '${_fmt(totalFrictionLossM)} م — تقدير محافظ للقطاع النشط',
            ),
          )
          ..add(
            totalFrictionLossM <= (dripBudget?.totalM ?? 0) + 1e-9
                ? IrrigationResultLine.ok(
                    'فاقد الضغط للشبكة',
                    'ضمن حد 20% من ضغط التشغيل (${_fmt(dripBudget?.totalM ?? 0)} م)',
                  )
                : IrrigationResultLine.warn(
                    'فاقد الضغط للشبكة',
                    '${_fmt(totalFrictionLossM)} م أعلى من الحد ${_fmt(dripBudget?.totalM ?? 0)} م؛ التصميم يحتاج أقطارًا/مسارات مختلفة.',
                  ),
          );
      }

      final pump = IrrigationCalc.pump(
        flowM3h: designFlow,
        staticLiftM: _v('lift'),
        operatingHeadM: _v('head'),
        frictionLossM: totalFrictionLossM,
        minorLossPct: _v('minor'),
        equipmentLossM: _v('equip'),
        pumpEfficiency: _v('pumpEff') / 100,
        motorEfficiency: _v('motorEff') / 100,
      );
      pumpResult = pump;
      lines.add(const IrrigationResultLine.section('المضخة'));
      if (pump == null) {
        lines.add(
          const IrrigationResultLine.warn(
            'المضخة',
            'تأكد من الكفاءات (1 إلى 100%) وإن الفواقد مش سالبة',
          ),
        );
      } else {
        lines
          ..add(
            IrrigationResultLine.row(
              'الضغط الكلي المطلوب',
              '${_fmt(pump.totalHeadM)} م',
            ),
          )
          ..add(
            IrrigationResultLine.row('التصرف', '${_fmt(designFlow)} م³/ساعة'),
          )
          ..add(
            IrrigationResultLine.row(
              'القدرة الهيدروليكية',
              '${_fmt(pump.hydraulicKw)} كيلوواط',
            ),
          )
          ..add(
            IrrigationResultLine.row(
              'قدرة عمود المضخة',
              '${_fmt(pump.shaftKw)} كيلوواط',
            ),
          )
          ..add(
            IrrigationResultLine.ok(
              'المحرك المقترح (مع هامش 15%)',
              '${_fmt(pump.recommendedMotorKw)} كيلوواط ≈ ${_fmt(pump.recommendedMotorHp, 1)} حصان',
            ),
          );
      }
    }

    final dxf = _buildDxf2d(
      drip: dripResult,
      sprinkler: sprinklerResult,
      surface: surfaceResult,
      pivot: pivotResult,
      mainPipe: mainPipe,
      pump: pumpResult,
      dripSubMainLossM: dripSubMainLossM,
      fieldLayout: fieldLayout,
    );

    final bom = _buildBom(
      drip: dripResult,
      sprinkler: sprinklerResult,
      surface: surfaceResult,
      pivot: pivotResult,
      pump: pumpResult,
      mainPipe: mainPipe,
      fieldLayout: fieldLayout,
    );
    if (bom != null) {
      lines
        ..add(const IrrigationResultLine.section('بوليصة المشتريات'))
        ..add(IrrigationResultLine.row('عدد البنود', '${bom.lines} بند'))
        ..add(
          const IrrigationResultLine.ok(
            'قائمة بدون أسعار',
            'اطلب عرض سعر من المورد',
          ),
        );
    }

    final dxf3d = dxf == null
        ? null
        : _buildDxf3d(
            designFlow,
            mainPipeChoice: mainPipe,
            pumpResult: pumpResult,
            drip: dripResult,
            dripSubMainLossM: dripSubMainLossM,
            fieldLayout: fieldLayout,
          );

    setState(() {
      _results = lines;
      _bom = bom;
      _dxf = dxf;
      _dxf3d = dxf3d;
    });
  }

  /// يبني مخطط DXF ثنائي الأبعاد بعد اكتمال حساب الماسورة الرئيسية والمضخة.
  String? _buildDxf2d({
    required DripResult? drip,
    required SprinklerResult? sprinkler,
    required SurfaceResult? surface,
    required PivotResult? pivot,
    required PipeChoice? mainPipe,
    required PumpResult? pump,
    required double dripSubMainLossM,
    required DripFieldLayout? fieldLayout,
  }) {
    if (drip != null) {
      final area =
          fieldLayout?.areaM2 ??
          _plotsAreaM2 ??
          IrrigationCalc.areaToM2(_v('area'), _unit);
      final length = _lateralLengthM;
      final width = area / length;
      final sectors = _v('sectors').round();
      final dripBudget = _dripLossBudget;
      final subMainLengths = _subMainLengths(fieldLayout, sectors);
      final subMain = IrrigationCalc.pickDiameter(
        flowM3h: drip.maxSectorFlowM3h,
        lengthM:
            subMainLengths?.maximumM ??
            (width / sectors > 0 ? width / sectors : width),
        maxLossM: dripBudget?.subMainM,
      );
      return IrrigationDxf.drip(
        widthM: width,
        lengthM: length,
        plots: _plots,
        fieldLayout: fieldLayout,
        sectorFlowsM3h: drip.sectorFlowsM3h,
        rowSpacingM: _v('rowSp'),
        plantSpacingM: _v('plantSp'),
        emittersPerPlant: _v('emitters').round(),
        sectors: sectors,
        concurrentSectors: drip.concurrentSectors,
        mainPipeMm: mainPipe?.diameterMm.round(),
        mainPipeOk: mainPipe?.ok ?? false,
        subMainPipeMm: subMain.diameterMm.round(),
        subMainPipeOk: subMain.ok,
        lateralPipeMm: _lateralDia,
        mainLengthM: _v('mainLen'),
        emitterLph: _v('emitterLph'),
        sectorFlowM3h: drip.sectorFlowM3h,
        designFlowM3h: drip.designFlowM3h,
        pumpKw: pump?.recommendedMotorKw,
        requiredPumpHeadM: pump?.totalHeadM,
        totalNetworkLossM:
            drip.lateralLossM + dripSubMainLossM + (mainPipe?.lossM ?? 0),
        dimensionsEstimated: _plots == null && fieldLayout == null,
      );
    }
    if (sprinkler != null) {
      final area = IrrigationCalc.areaToM2(_v('area'), _unit);
      final dims = IrrigationDxf.fieldDims(area, _v('aspect'));
      return IrrigationDxf.sprinkler(
        widthM: dims.width,
        lengthM: dims.length,
        spacingAlongM: _v('sAlong'),
        spacingAcrossM: _v('sAcross'),
      );
    }
    if (surface != null) {
      final area = IrrigationCalc.areaToM2(_v('area'), _unit);
      final dims = IrrigationDxf.fieldDims(area, _v('aspect'));
      return IrrigationDxf.surface(
        widthM: dims.width,
        lengthM: dims.length,
        furrowSpacingM: _v('furrow'),
      );
    }
    if (pivot != null) {
      return IrrigationDxf.pivot(radiusM: _v('radius'));
    }
    return null;
  }

  IrrigationBom? _buildBom({
    required DripResult? drip,
    required SprinklerResult? sprinkler,
    required SurfaceResult? surface,
    required PivotResult? pivot,
    required PumpResult? pump,
    required PipeChoice? mainPipe,
    required DripFieldLayout? fieldLayout,
  }) {
    final mainDiameter = mainPipe?.diameterMm ?? 50;
    switch (_type) {
      case IrrigationType.drip:
        if (drip == null) return null;
        final dripBudget = _dripLossBudget;
        final sectors = _v('sectors').round();
        final subMainLengths = _subMainLengths(fieldLayout, sectors);
        final subMainLengthM =
            subMainLengths?.maximumM ??
            dripBudget?.subMainLengthM ??
            (_designAreaM2 / _lateralLengthM / sectors);
        final subMain = IrrigationCalc.pickDiameter(
          flowM3h: drip.maxSectorFlowM3h,
          lengthM: subMainLengthM,
          maxLossM: dripBudget?.subMainM,
        );
        return IrrigationBomService.buildDrip(
          areaM2:
              fieldLayout?.areaM2 ??
              _plotsAreaM2 ??
              IrrigationCalc.areaToM2(_v('area'), _unit),
          lateralTotalLengthM: drip.lateralTotalLengthM,
          totalEmitters: drip.totalEmitters,
          emitterLph: _v('emitterLph'),
          lateralLengthM: _lateralLengthM,
          lateralDiameterMm: _lateralDia,
          mainLengthM: _v('mainLen'),
          mainDiameterMm: mainDiameter,
          sectors: sectors,
          sectorFlowM3h: drip.sectorFlowM3h,
          concurrentSectors: drip.concurrentSectors,
          maxSectorFlowM3h: drip.maxSectorFlowM3h,
          designFlowM3h: drip.designFlowM3h,
          subMainLengthM: subMainLengthM,
          subMainTotalLengthM:
              subMainLengths?.totalM ?? dripBudget?.subMainTotalLengthM,
          subMainDiameterMm: subMain.diameterMm,
          mainPipeOk: mainPipe?.ok ?? false,
          subMainPipeOk: subMain.ok,
          motorKw: pump?.recommendedMotorKw,
          motorHp: pump?.recommendedMotorHp,
          totalHeadM: pump?.totalHeadM,
        );
      case IrrigationType.sprinkler:
        if (sprinkler == null) return null;
        final dims = IrrigationDxf.fieldDims(
          IrrigationCalc.areaToM2(_v('area'), _unit),
          _v('aspect'),
        );
        final perLateral = (dims.length / _v('sAlong')).ceil();
        final lateralPipe = IrrigationCalc.pickDiameter(
          flowM3h: perLateral * _v('spr'),
          lengthM: dims.length,
        );
        return IrrigationBomService.buildSprinkler(
          areaM2: IrrigationCalc.areaToM2(_v('area'), _unit),
          fieldWidthM: dims.width,
          fieldLengthM: dims.length,
          spacingAcrossM: _v('sAcross'),
          spacingAlongM: _v('sAlong'),
          sprinklerFlowM3h: _v('spr'),
          sprinklers: sprinkler.sprinklers,
          sectors: _v('sectors').round(),
          sectorFlowM3h: sprinkler.sectorFlowM3h,
          mainLengthM: _v('mainLen'),
          mainDiameterMm: mainDiameter,
          lateralDiameterMm: lateralPipe.diameterMm,
          motorKw: pump?.recommendedMotorKw,
          motorHp: pump?.recommendedMotorHp,
          totalHeadM: pump?.totalHeadM,
        );
      case IrrigationType.surface:
        if (surface == null) return null;
        final dims = IrrigationDxf.fieldDims(
          IrrigationCalc.areaToM2(_v('area'), _unit),
          _v('aspect'),
        );
        return IrrigationBomService.buildSurface(
          areaM2: IrrigationCalc.areaToM2(_v('area'), _unit),
          fieldWidthM: dims.width,
          furrowSpacingM: _v('furrow'),
          streamLps: _v('stream'),
        );
      case IrrigationType.pivot:
        if (pivot == null) return null;
        return IrrigationBomService.buildPivot(
          radiusM: _v('radius'),
          flowM3h: pivot.flowM3h,
          mainLengthM: _v('mainLen'),
          mainDiameterMm: mainDiameter,
          motorKw: pump?.recommendedMotorKw,
          motorHp: pump?.recommendedMotorHp,
          totalHeadM: pump?.totalHeadM,
        );
    }
  }

  void _openBom() {
    final bom = _bom;
    if (bom == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => IrrigationBomScreen(bom: bom)),
    );
  }

  String _buildDxf3d(
    double? designFlow, {
    required PipeChoice? mainPipeChoice,
    required PumpResult? pumpResult,
    required DripResult? drip,
    required double dripSubMainLossM,
    required DripFieldLayout? fieldLayout,
  }) {
    final mainLengthM = _v('mainLen');
    final fieldZ = _v('groundZ');
    final pumpZ = _v('pumpZ');
    switch (_type) {
      case IrrigationType.drip:
        final area =
            fieldLayout?.areaM2 ??
            _plotsAreaM2 ??
            IrrigationCalc.areaToM2(_v('area'), _unit);
        final length = _lateralLengthM;
        final width = area / length;
        final sectors = _v('sectors').round();
        final dripBudget = _dripLossBudget;
        final subMainLengths = _subMainLengths(fieldLayout, sectors);
        final subMain = IrrigationCalc.pickDiameter(
          flowM3h: drip?.maxSectorFlowM3h ?? 0,
          lengthM:
              subMainLengths?.maximumM ??
              (width / sectors > 0 ? width / sectors : width),
          maxLossM: dripBudget?.subMainM,
        );
        return IrrigationDxf3d.drip(
          widthM: width,
          lengthM: length,
          plots: _plots,
          fieldLayout: fieldLayout,
          sectorFlowsM3h: drip?.sectorFlowsM3h,
          rowSpacingM: _v('rowSp'),
          plantSpacingM: _v('plantSp'),
          emittersPerPlant: _v('emitters').round(),
          emitterLph: _v('emitterLph'),
          sectors: sectors,
          concurrentSectors: drip?.concurrentSectors ?? 1,
          mainLengthM: mainLengthM,
          mainPipeMm: mainPipeChoice?.diameterMm ?? 50,
          mainPipeOk: mainPipeChoice?.ok ?? false,
          subMainPipeMm: subMain.diameterMm,
          subMainPipeOk: subMain.ok,
          lateralPipeMm: _lateralDia,
          fieldZ: fieldZ,
          pumpZ: pumpZ,
          sectorFlowM3h: drip?.sectorFlowM3h ?? 0,
          designFlowM3h: drip?.designFlowM3h,
          pumpKw: pumpResult?.recommendedMotorKw ?? 0,
          requiredPumpHeadM: pumpResult?.totalHeadM,
          totalNetworkLossM: pumpResult == null
              ? null
              : (mainPipeChoice?.lossM ?? 0) +
                    dripSubMainLossM +
                    (drip?.lateralLossM ?? 0),
          dimensionsEstimated: _plots == null && fieldLayout == null,
        );
      case IrrigationType.sprinkler:
        final area = IrrigationCalc.areaToM2(_v('area'), _unit);
        final dims = IrrigationDxf.fieldDims(area, _v('aspect'));
        final sprinklersPerLateral = (dims.length / _v('sAlong')).ceil();
        final lateralFlow = sprinklersPerLateral * _v('spr');
        final lateralPipe = IrrigationCalc.pickDiameter(
          flowM3h: lateralFlow,
          lengthM: dims.length,
        );
        return IrrigationDxf3d.sprinkler(
          widthM: dims.width,
          lengthM: dims.length,
          spacingAlongM: _v('sAlong'),
          spacingAcrossM: _v('sAcross'),
          sprinklerFlowM3h: _v('spr'),
          sectors: _v('sectors').round(),
          mainLengthM: mainLengthM,
          mainPipeMm: mainPipeChoice?.diameterMm ?? 50,
          lateralPipeMm: lateralPipe.diameterMm,
          fieldZ: fieldZ,
          pumpZ: pumpZ,
          sectorFlowM3h: designFlow ?? 0,
          pumpKw: pumpResult?.recommendedMotorKw ?? 0,
        );
      case IrrigationType.surface:
        final area = IrrigationCalc.areaToM2(_v('area'), _unit);
        final dims = IrrigationDxf.fieldDims(area, _v('aspect'));
        return IrrigationDxf3d.surface(
          widthM: dims.width,
          lengthM: dims.length,
          furrowSpacingM: _v('furrow'),
          streamLps: _v('stream'),
          mainLengthM: mainLengthM,
          fieldZ: fieldZ,
          pumpZ: pumpZ,
        );
      case IrrigationType.pivot:
        return IrrigationDxf3d.pivot(
          radiusM: _v('radius'),
          mainLengthM: mainLengthM,
          mainPipeMm: mainPipeChoice?.diameterMm ?? 50,
          flowM3h: designFlow ?? 1,
          hoursPerRotation: _v('rotation'),
          fieldZ: fieldZ,
          pumpZ: pumpZ,
          pumpKw: pumpResult?.recommendedMotorKw ?? 0,
        );
    }
  }

  void _needLines(List<IrrigationResultLine> lines, WaterNeed n) {
    lines
      ..add(const IrrigationResultLine.section('احتياج المياه'))
      ..add(
        IrrigationResultLine.row(
          'الاحتياج الإجمالي اليومي',
          '${_fmt(n.grossDailyMm)} مم/يوم (${_fmt(n.dailyVolumeM3)} م³/يوم)',
        ),
      )
      ..add(
        IrrigationResultLine.row(
          'عمق الريّة الواحدة',
          '${_fmt(n.grossPerIrrigationMm)} مم',
        ),
      )
      ..add(
        IrrigationResultLine.row(
          'حجم الريّة الواحدة',
          '${_fmt(n.perIrrigationVolumeM3)} م³',
        ),
      );
  }

  // ───────────────────── التصدير ─────────────────────
  Future<void> _exportDxf() async {
    final dxf = _dxf;
    if (dxf == null) return;

    setState(() => _isExporting = true);

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 2,
              ),
            ),
            SizedBox(width: 16),
            Text('جاري إنشاء الملف...'),
          ],
        ),
        duration: Duration(seconds: 5),
      ),
    );

    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/irrigation_layout.dxf');
      await file.writeAsString(dxf);

      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'مخطط الري (DXF) - تطبيق نباتي',
        ),
      );
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
      if (mounted) _snack('تعذر إنشاء الملف');
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _exportDxf3d() async {
    final dxf = _dxf3d;
    if (dxf == null) return;
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/irrigation_layout_3d.dxf');
      await file.writeAsString(dxf);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'مخطط الري ثلاثي الأبعاد (DXF) - تطبيق نباتي',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      _snack('تعذر إنشاء ملف DXF ثلاثي الأبعاد');
    }
  }

  // ───────────────────── الواجهة ─────────────────────
  InputDecoration _dec(String label, {String? suffix}) => InputDecoration(
    labelText: label,
    suffixText: suffix,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
  );

  Widget _field(String key, {String? suffix, String? label}) => TextField(
    controller: _ctrl(key),
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    textInputAction: TextInputAction.next,
    decoration: _dec(label ?? _labels[key] ?? key, suffix: suffix),
  );

  Widget _gap() => const SizedBox(height: 12);

  Widget _two(Widget a, Widget b) => Row(
    children: [
      Expanded(child: a),
      const SizedBox(width: 10),
      Expanded(child: b),
    ],
  );

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 10),
    child: Text(
      t,
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
    ),
  );

  Widget _areaRow() => _two(
    _field('area'),
    DropdownButtonFormField<AreaUnit>(
      initialValue: _unit,
      decoration: _dec('الوحدة'),
      items: const [
        DropdownMenuItem(value: AreaUnit.feddan, child: Text('فدان')),
        DropdownMenuItem(value: AreaUnit.hectare, child: Text('هكتار')),
        DropdownMenuItem(value: AreaUnit.squareMeter, child: Text('متر مربع')),
      ],
      onChanged: (v) => setState(() => _unit = v ?? AreaUnit.feddan),
    ),
  );

  Widget _hint(String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(text, style: const TextStyle(fontSize: 11, color: Colors.grey)),
  );

  Widget _cropField() => DropdownButtonFormField<String>(
    initialValue: _crop?.id,
    isExpanded: true,
    decoration: _dec('المحصول'),
    items: [
      for (final group in CropGroup.values) ...[
        DropdownMenuItem<String>(
          value: 'group-${group.name}',
          enabled: false,
          child: Text(
            group.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.grey.shade600,
            ),
          ),
        ),
        for (final crop in CropProfile.all.where((c) => c.group == group))
          DropdownMenuItem<String>(value: crop.id, child: Text(crop.nameAr)),
      ],
    ],
    onChanged: (id) => _selectCrop(id == null ? null : CropProfile.byId(id)),
  );

  Widget _stageField() => DropdownButtonFormField<IrrigationGrowthStage>(
    initialValue: _stage,
    isExpanded: true,
    decoration: _dec('مرحلة النمو'),
    items: [
      for (final stage in IrrigationGrowthStage.values)
        DropdownMenuItem(value: stage, child: Text(stage.label)),
    ],
    onChanged: _selectStage,
  );

  Widget _soilField() => DropdownButtonFormField<String>(
    initialValue: _soil?.id,
    isExpanded: true,
    decoration: _dec('نوع التربة'),
    items: [
      for (final soil in SoilProfile.all)
        DropdownMenuItem(value: soil.id, child: Text(soil.nameAr)),
    ],
    onChanged: (id) => _selectSoil(id == null ? null : SoilProfile.byId(id)),
  );

  Widget _areaPresets() => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final preset in _areaPresetValues)
          ActionChip(
            label: Text(_numText(preset), style: const TextStyle(fontSize: 12)),
            onPressed: () => setState(() {
              _unit = AreaUnit.feddan;
              _ctrl('area').text = _numText(preset);
              _applySuggestedInterval();
              _results = const [];
            }),
          ),
      ],
    ),
  );

  List<Widget> _typeInputs() {
    switch (_type) {
      case IrrigationType.drip:
        {
          return [
            _title('بيانات التنقيط'),
            _two(_field('rowSp', suffix: 'م'), _field('plantSp', suffix: 'م')),
            _gap(),
            _two(_field('emitters'), _field('emitterLph', suffix: 'لتر/س')),
            _gap(),
            _two(
              _field('latLen', suffix: 'م'),
              DropdownButtonFormField<double>(
                initialValue: _lateralDia,
                decoration: _dec('قطر الخط الفرعي (مم)'),
                items: const [12.0, 16.0, 20.0, 25.0]
                    .map(
                      (d) =>
                          DropdownMenuItem(value: d, child: Text(_fmt(d, 0))),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _lateralDia = v ?? 16),
              ),
            ),
            _gap(),
            _two(_field('sectors'), _field('parallelSectors')),
            _gap(),
            _field('head', suffix: 'م'),
            _gap(),
            _hint(
              'تصرف الرئيسي والمضخة = تصرف القطاع الواحد × القطاعات المتزامنة. زمن الري الكلي يُحسب على دفعات حسب هذا العدد.',
            ),
            TextField(
              controller: _ctrl('plots'),
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.next,
              decoration: _dec('أبعاد القطع (اختياري)'),
            ),
            _hint(
              'للحقول المستطيلة فقط: العرضxالطول بالمتر، وافصل القطع بفاصلة، مثال 50x200، 30x150. لا تكتب الأبعاد المستطيلة مع المضلع في نفس التصميم.',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _ctrl('zones'),
              minLines: 3,
              maxLines: 6,
              keyboardType: TextInputType.multiline,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.newline,
              decoration: _dec('إحداثيات مناطق الري غير المنتظمة (اختياري)'),
            ),
            _hint(
              'اكتب نقاط كل مضلع x,y بالمتر المحلي مفصولة بفاصلة منقوطة، مثال: 0,0; 0,50; 100,50; 100,0. افصل المناطق المستقلة بعلامة |. المضلع يُغلق تلقائيًا، ومساحته تحدد المساحة والخطوط المقصوصة؛ لازم تكون كل منطقة بسيطة وغير متداخلة.',
            ),
          ];
        }
      case IrrigationType.sprinkler:
        {
          return [
            _title('بيانات الرش'),
            _two(_field('spr', suffix: 'م³/س'), _field('head', suffix: 'م')),
            _gap(),
            _two(_field('sAlong', suffix: 'م'), _field('sAcross', suffix: 'م')),
            _gap(),
            _two(
              _field('sectors'),
              _field('infil', suffix: 'مم/س', label: 'تسرب التربة (اختياري)'),
            ),
            _gap(),
            _field('aspect'),
          ];
        }
      case IrrigationType.surface:
        {
          return [
            _title('بيانات الري السطحي'),
            _two(
              _field('stream', suffix: 'لتر/ث'),
              _field('furrow', suffix: 'م'),
            ),
            _gap(),
            _field('aspect'),
          ];
        }
      case IrrigationType.pivot:
        {
          return [
            _title('بيانات البيفوت'),
            _two(
              _field('radius', suffix: 'م'),
              _field('rotation', suffix: 'ساعة'),
            ),
            _gap(),
            _field('head', suffix: 'م', label: 'ضغط تشغيل البيفوت'),
          ];
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'حاسبة تصميم شبكات الري',
          style: TextStyle(color: Colors.white),
        ),
        backgroundColor: _blue,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            IrrigationTypeChips(type: _type, onSelected: _selectType),
            _title('المحصول والتربة'),
            _cropField(),
            _gap(),
            _two(_stageField(), _soilField()),
            if (_isManualCrop) ...[
              _gap(),
              _field('rootDepth', suffix: 'م', label: 'عمق الجذور'),
            ],
            _hint(
              _isManualCrop
                  ? 'محصول آخر: اكتب معامل المحصول Kc وعمق الجذور والمسافات من بيانات محطتك.'
                  : 'اختيار المحصول ومرحلة النمو بيحدّد Kc، بدون ما تحتاج تعرف الرقم.',
            ),
            _title('المساحة والاحتياج المائي'),
            if (_type == IrrigationType.pivot)
              const Text(
                'مساحة البيفوت بتتحسب من نصف القطر.',
                style: TextStyle(color: Colors.grey),
              )
            else ...[
              _areaRow(),
              _areaPresets(),
              _hint(
                'اختر مساحة جاهزة أو اكتبها بأي وحدة — الحد الأقصى ${IrrigationAgronomy.maxAreaLabel(_unitLabel)}.',
              ),
            ],
            _gap(),
            _field('eto', suffix: 'مم/يوم'),
            _gap(),
            _field('kc'),
            _hint(
              'اتركه كما هو بعد اختيار المحصول، أو عدّله لو عندك قياس مختلف.',
            ),
            _gap(),
            _two(_field('eff', suffix: '%'), _field('interval', suffix: 'يوم')),
            if (_suggestedInterval != null)
              _hint(
                'الفترة المقترحة من التربة والمحصول: ${_numText(_suggestedInterval!)} يوم.',
              ),
            if (_type != IrrigationType.pivot) ...[
              _gap(),
              _field('hours', suffix: 'ساعة'),
            ],
            ..._typeInputs(),
            _title('موقع الشبكة للنموذج ثلاثي الأبعاد'),
            _two(
              _field('mainLen', suffix: 'م', label: 'بعد المضخة عن الحقل'),
              _field('groundZ', suffix: 'م', label: 'منسوب سطح الحقل'),
            ),
            _gap(),
            _field('pumpZ', suffix: 'م', label: 'منسوب المضخة'),
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'أدخل منسوب المضخة والحقل بالنسبة إلى مرجع ارتفاع واحد. اتركهما 0 إذا لم تتوفر بيانات مناسيب.',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
            if (_needsPump) ...[
              _title('الماسورة الرئيسية والمضخة'),
              _two(_field('lift', suffix: 'م'), _field('equip', suffix: 'م')),
              _gap(),
              _two(
                _field('minor', suffix: '%'),
                _field('pumpEff', suffix: '%'),
              ),
              _gap(),
              _field('motorEff', suffix: '%'),
            ],
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _calculate,
              icon: const Icon(Icons.calculate),
              label: const Text('احسب', style: TextStyle(fontSize: 16)),
              style: ElevatedButton.styleFrom(
                backgroundColor: _blue,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            if (_results.isNotEmpty)
              IrrigationResultCard(
                lines: _results,
                bomReady: _bom != null,
                onOpenBom: _openBom,
                dxfReady: _dxf != null,
                dxf3dReady: _dxf3d != null,
                exporting: _isExporting,
                onExportDxf: _exportDxf,
                onExportDxf3d: _exportDxf3d,
              ),
            const SizedBox(height: 100),
          ],
        ),
      ),
    );
  }
}

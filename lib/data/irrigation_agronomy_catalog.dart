import '../services/irrigation_planner_service.dart'
    show IrrigationGrowthStage;

/// مجموعات المحاصيل المستخدمة في تنظيم قائمة الاختيار.
enum CropGroup { cereal, industrial, fodder, vegetable, fruit, palm, herb, other }

extension CropGroupLabel on CropGroup {
  String get label => switch (this) {
        CropGroup.cereal => 'حبوب وبذور',
        CropGroup.industrial => 'محاصيل صناعية وسكرية',
        CropGroup.fodder => 'أعلاف',
        CropGroup.vegetable => 'خضر',
        CropGroup.fruit => 'فاكهة',
        CropGroup.palm => 'نخيل',
        CropGroup.herb => 'أعشاب وطبية وعطرية',
        CropGroup.other => 'أخرى',
      };
}

/// معاملات محصول مرجعية مبنية على FAO-56 (جدول 12) مع قيم قياسية شائعة في مصر
/// والمنطقة العربية، ومقرّبة لتناسب التصميم الميداني المبسّط.
///
/// - [kcInitial] / [kcMidSeason] / [kcLateSeason]: معامل المحصول حسب مرحلة النمو.
/// - [rootDepthM]: عمق الجذور الفعّال (متر) ويُستخدم في حساب الفترة بين الريات.
/// - [rowSpacingM] / [plantSpacingM]: شبكة الزراعة، وتُستخدم عند التصميم بالتنقيط
///   كمسافة بين الخطوط ومسافة بين النقاطات.
/// - [emittersPerPlant]: عدد النقاطات لكل وحدة زراعة (نبات أو شجرة).
///
/// القيم إرشادية وليست بديلًا عن قياس الحقل؛ ويمكن للمستخدم تعديل Kc والمسافات
/// يدويًا بعد اختيار المحصول.
class CropProfile {
  const CropProfile({
    required this.id,
    required this.nameAr,
    required this.group,
    required this.kcInitial,
    required this.kcMidSeason,
    required this.kcLateSeason,
    required this.rootDepthM,
    required this.rowSpacingM,
    required this.plantSpacingM,
    this.emittersPerPlant = 1,
  });

  final String id;
  final String nameAr;
  final CropGroup group;
  final double kcInitial;
  final double kcMidSeason;
  final double kcLateSeason;
  final double rootDepthM;
  final double rowSpacingM;
  final double plantSpacingM;
  final int emittersPerPlant;

  double kcFor(IrrigationGrowthStage stage) => switch (stage) {
        IrrigationGrowthStage.initial => kcInitial,
        IrrigationGrowthStage.midSeason => kcMidSeason,
        IrrigationGrowthStage.lateSeason => kcLateSeason,
      };

  /// معرّف محصول «أخرى»: بيانات إرشادية يكتب المستخدم قيمه مكانها.
  static const String manualId = 'other';

  /// هل يجب على المستخدم إدخال معاملات المحصول يدويًا؟
  bool get isManual => id == manualId;

  /// كل المحاصيل المتاحة في الحاسبة.
  static const List<CropProfile> all = <CropProfile>[
    // ── حبوب وبذور ──
    CropProfile(id: 'wheat', nameAr: 'قمح', group: CropGroup.cereal, kcInitial: 0.40, kcMidSeason: 1.15, kcLateSeason: 0.30, rootDepthM: 1.50, rowSpacingM: 0.60, plantSpacingM: 0.25),
    CropProfile(id: 'barley', nameAr: 'شعير', group: CropGroup.cereal, kcInitial: 0.35, kcMidSeason: 1.10, kcLateSeason: 0.30, rootDepthM: 1.20, rowSpacingM: 0.60, plantSpacingM: 0.25),
    CropProfile(id: 'maize', nameAr: 'ذرة شامية', group: CropGroup.cereal, kcInitial: 0.40, kcMidSeason: 1.20, kcLateSeason: 0.50, rootDepthM: 1.20, rowSpacingM: 0.80, plantSpacingM: 0.30),
    CropProfile(id: 'sorghum', nameAr: 'ذرة رفيعة (سورجم)', group: CropGroup.cereal, kcInitial: 0.40, kcMidSeason: 1.05, kcLateSeason: 0.45, rootDepthM: 1.20, rowSpacingM: 0.80, plantSpacingM: 0.30),
    CropProfile(id: 'rice', nameAr: 'أرز', group: CropGroup.cereal, kcInitial: 1.05, kcMidSeason: 1.20, kcLateSeason: 0.90, rootDepthM: 0.60, rowSpacingM: 0.40, plantSpacingM: 0.20),
    CropProfile(id: 'pearl-millet', nameAr: 'دخن', group: CropGroup.cereal, kcInitial: 0.35, kcMidSeason: 1.00, kcLateSeason: 0.40, rootDepthM: 1.00, rowSpacingM: 0.70, plantSpacingM: 0.20),
    CropProfile(id: 'lupin', nameAr: 'ترمس', group: CropGroup.cereal, kcInitial: 0.45, kcMidSeason: 1.10, kcLateSeason: 0.50, rootDepthM: 0.80, rowSpacingM: 0.60, plantSpacingM: 0.15),
    CropProfile(id: 'lentil', nameAr: 'عدس', group: CropGroup.cereal, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.45, rootDepthM: 0.80, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'chickpea', nameAr: 'حمص', group: CropGroup.cereal, kcInitial: 0.40, kcMidSeason: 1.05, kcLateSeason: 0.50, rootDepthM: 0.90, rowSpacingM: 0.60, plantSpacingM: 0.20),

    // ── محاصيل صناعية وسكرية ──
    CropProfile(id: 'cotton', nameAr: 'قطن', group: CropGroup.industrial, kcInitial: 0.35, kcMidSeason: 1.18, kcLateSeason: 0.60, rootDepthM: 1.20, rowSpacingM: 0.90, plantSpacingM: 0.30),
    CropProfile(id: 'sugarcane', nameAr: 'قصب سكر', group: CropGroup.industrial, kcInitial: 0.40, kcMidSeason: 1.25, kcLateSeason: 0.75, rootDepthM: 1.50, rowSpacingM: 1.40, plantSpacingM: 0.40),
    CropProfile(id: 'sugar-beet', nameAr: 'بنجر سكر', group: CropGroup.industrial, kcInitial: 0.35, kcMidSeason: 1.15, kcLateSeason: 0.70, rootDepthM: 1.20, rowSpacingM: 0.60, plantSpacingM: 0.20),
    CropProfile(id: 'soybean', nameAr: 'فول صويا', group: CropGroup.industrial, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.50, rootDepthM: 0.90, rowSpacingM: 0.70, plantSpacingM: 0.15),
    CropProfile(id: 'sunflower', nameAr: 'عباد الشمس', group: CropGroup.industrial, kcInitial: 0.35, kcMidSeason: 1.10, kcLateSeason: 0.55, rootDepthM: 1.20, rowSpacingM: 0.75, plantSpacingM: 0.30),
    CropProfile(id: 'sesame', nameAr: 'سمسم', group: CropGroup.industrial, kcInitial: 0.35, kcMidSeason: 1.10, kcLateSeason: 0.45, rootDepthM: 0.90, rowSpacingM: 0.70, plantSpacingM: 0.15),
    CropProfile(id: 'peanut', nameAr: 'فول سوداني', group: CropGroup.industrial, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.55, rootDepthM: 0.80, rowSpacingM: 0.70, plantSpacingM: 0.20),
    CropProfile(id: 'flax', nameAr: 'كتان', group: CropGroup.industrial, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.35, rootDepthM: 1.00, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'fennel', nameAr: 'شمر', group: CropGroup.industrial, kcInitial: 0.35, kcMidSeason: 1.05, kcLateSeason: 0.40, rootDepthM: 0.70, rowSpacingM: 0.50, plantSpacingM: 0.20),

    // ── أعلاف ──
    CropProfile(id: 'alfalfa', nameAr: 'برسيم حجازي', group: CropGroup.fodder, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.95, rootDepthM: 1.80, rowSpacingM: 0.40, plantSpacingM: 0.20),
    CropProfile(id: 'clover', nameAr: 'برسيم مسقاوي', group: CropGroup.fodder, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.90, rootDepthM: 1.20, rowSpacingM: 0.40, plantSpacingM: 0.20),
    CropProfile(id: 'fodder-sorghum', nameAr: 'سورجم علف', group: CropGroup.fodder, kcInitial: 0.40, kcMidSeason: 1.10, kcLateSeason: 0.55, rootDepthM: 1.20, rowSpacingM: 0.40, plantSpacingM: 0.20),
    CropProfile(id: 'fodder-maize', nameAr: 'ذرة علف', group: CropGroup.fodder, kcInitial: 0.40, kcMidSeason: 1.20, kcLateSeason: 0.60, rootDepthM: 1.20, rowSpacingM: 0.80, plantSpacingM: 0.30),
    CropProfile(id: 'sudan-grass', nameAr: 'حشيشة السودان', group: CropGroup.fodder, kcInitial: 0.40, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 1.00, rowSpacingM: 0.40, plantSpacingM: 0.20),

    // ── خضر ──
    CropProfile(id: 'tomato', nameAr: 'طماطم', group: CropGroup.vegetable, kcInitial: 0.60, kcMidSeason: 1.15, kcLateSeason: 0.80, rootDepthM: 1.00, rowSpacingM: 1.20, plantSpacingM: 0.40),
    CropProfile(id: 'potato', nameAr: 'بطاطس', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.15, kcLateSeason: 0.75, rootDepthM: 0.50, rowSpacingM: 0.80, plantSpacingM: 0.30),
    CropProfile(id: 'cucumber', nameAr: 'خيار', group: CropGroup.vegetable, kcInitial: 0.60, kcMidSeason: 1.00, kcLateSeason: 0.75, rootDepthM: 0.70, rowSpacingM: 1.00, plantSpacingM: 0.30),
    CropProfile(id: 'zucchini', nameAr: 'كوسة', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.00, kcLateSeason: 0.80, rootDepthM: 0.70, rowSpacingM: 1.00, plantSpacingM: 0.50),
    CropProfile(id: 'eggplant', nameAr: 'باذنجان', group: CropGroup.vegetable, kcInitial: 0.60, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 0.90, rowSpacingM: 1.00, plantSpacingM: 0.50),
    CropProfile(id: 'pepper', nameAr: 'فلفل', group: CropGroup.vegetable, kcInitial: 0.60, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 0.70, rowSpacingM: 0.90, plantSpacingM: 0.40),
    CropProfile(id: 'okra', nameAr: 'بامية', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.00, kcLateSeason: 0.80, rootDepthM: 0.70, rowSpacingM: 0.80, plantSpacingM: 0.30),
    CropProfile(id: 'cabbage', nameAr: 'ملفوف', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.60, rowSpacingM: 0.70, plantSpacingM: 0.40),
    CropProfile(id: 'cauliflower', nameAr: 'قرنبيط', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.60, rowSpacingM: 0.70, plantSpacingM: 0.40),
    CropProfile(id: 'carrot', nameAr: 'جزر', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.50, rowSpacingM: 0.50, plantSpacingM: 0.10),
    CropProfile(id: 'table-beet', nameAr: 'بنجر (طاولة)', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.50, rowSpacingM: 0.50, plantSpacingM: 0.10),
    CropProfile(id: 'spinach', nameAr: 'سبانخ', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.00, kcLateSeason: 0.95, rootDepthM: 0.30, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'lettuce', nameAr: 'خس', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.00, kcLateSeason: 0.95, rootDepthM: 0.30, rowSpacingM: 0.50, plantSpacingM: 0.30),
    CropProfile(id: 'parsley', nameAr: 'بقدونس', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.30, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'coriander', nameAr: 'كزبرة', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.30, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'dill', nameAr: 'شبت', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.30, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'radish', nameAr: 'فجل', group: CropGroup.vegetable, kcInitial: 0.60, kcMidSeason: 0.90, kcLateSeason: 0.85, rootDepthM: 0.30, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'peas', nameAr: 'بسلة', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.15, kcLateSeason: 0.30, rootDepthM: 0.60, rowSpacingM: 0.70, plantSpacingM: 0.20),
    CropProfile(id: 'green-onion', nameAr: 'بصل أخضر', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.00, kcLateSeason: 0.95, rootDepthM: 0.40, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'onion', nameAr: 'بصل', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.75, rootDepthM: 0.40, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'garlic', nameAr: 'ثوم', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.00, kcLateSeason: 0.70, rootDepthM: 0.40, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'molokhia', nameAr: 'ملوخية', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.95, rootDepthM: 0.40, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'rocket', nameAr: 'جرجير', group: CropGroup.vegetable, kcInitial: 0.70, kcMidSeason: 1.00, kcLateSeason: 0.95, rootDepthM: 0.30, rowSpacingM: 0.30, plantSpacingM: 0.10),
    CropProfile(id: 'watermelon', nameAr: 'بطيخ', group: CropGroup.vegetable, kcInitial: 0.40, kcMidSeason: 1.05, kcLateSeason: 0.75, rootDepthM: 0.90, rowSpacingM: 2.00, plantSpacingM: 0.80),
    CropProfile(id: 'melon', nameAr: 'شمام', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.05, kcLateSeason: 0.75, rootDepthM: 0.80, rowSpacingM: 1.80, plantSpacingM: 0.60),
    CropProfile(id: 'strawberry', nameAr: 'فراولة', group: CropGroup.vegetable, kcInitial: 0.40, kcMidSeason: 0.85, kcLateSeason: 0.75, rootDepthM: 0.30, rowSpacingM: 0.80, plantSpacingM: 0.30),
    CropProfile(id: 'green-beans', nameAr: 'فاصوليا خضراء', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 0.60, rowSpacingM: 0.70, plantSpacingM: 0.15),
    CropProfile(id: 'faba-bean', nameAr: 'فول بلدي', group: CropGroup.vegetable, kcInitial: 0.45, kcMidSeason: 1.10, kcLateSeason: 0.55, rootDepthM: 0.80, rowSpacingM: 0.70, plantSpacingM: 0.20),
    CropProfile(id: 'cowpea', nameAr: 'لوبيا', group: CropGroup.vegetable, kcInitial: 0.50, kcMidSeason: 1.05, kcLateSeason: 0.80, rootDepthM: 0.70, rowSpacingM: 0.70, plantSpacingM: 0.20),

    // ── فاكهة ──
    CropProfile(id: 'banana', nameAr: 'موز', group: CropGroup.fruit, kcInitial: 0.50, kcMidSeason: 1.10, kcLateSeason: 1.00, rootDepthM: 0.80, rowSpacingM: 3.00, plantSpacingM: 2.50, emittersPerPlant: 2),
    CropProfile(id: 'mango', nameAr: 'مانجو', group: CropGroup.fruit, kcInitial: 0.40, kcMidSeason: 1.00, kcLateSeason: 0.75, rootDepthM: 1.20, rowSpacingM: 4.00, plantSpacingM: 4.00, emittersPerPlant: 2),
    CropProfile(id: 'orange', nameAr: 'برتقال', group: CropGroup.fruit, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.70, rootDepthM: 1.10, rowSpacingM: 5.00, plantSpacingM: 4.00, emittersPerPlant: 3),
    CropProfile(id: 'lemon', nameAr: 'ليمون', group: CropGroup.fruit, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.70, rootDepthM: 1.00, rowSpacingM: 5.00, plantSpacingM: 4.00, emittersPerPlant: 3),
    CropProfile(id: 'grape', nameAr: 'عنب', group: CropGroup.fruit, kcInitial: 0.30, kcMidSeason: 0.85, kcLateSeason: 0.45, rootDepthM: 1.00, rowSpacingM: 2.50, plantSpacingM: 2.00, emittersPerPlant: 2),
    CropProfile(id: 'olive', nameAr: 'زيتون', group: CropGroup.fruit, kcInitial: 0.60, kcMidSeason: 0.70, kcLateSeason: 0.65, rootDepthM: 1.40, rowSpacingM: 6.00, plantSpacingM: 5.00, emittersPerPlant: 3),
    CropProfile(id: 'apple', nameAr: 'تفاح', group: CropGroup.fruit, kcInitial: 0.50, kcMidSeason: 0.95, kcLateSeason: 0.75, rootDepthM: 1.50, rowSpacingM: 4.00, plantSpacingM: 3.00, emittersPerPlant: 2),
    CropProfile(id: 'peach', nameAr: 'خوخ', group: CropGroup.fruit, kcInitial: 0.45, kcMidSeason: 0.90, kcLateSeason: 0.65, rootDepthM: 1.40, rowSpacingM: 5.00, plantSpacingM: 4.00, emittersPerPlant: 2),
    CropProfile(id: 'apricot', nameAr: 'مشمش', group: CropGroup.fruit, kcInitial: 0.45, kcMidSeason: 0.90, kcLateSeason: 0.65, rootDepthM: 1.40, rowSpacingM: 5.00, plantSpacingM: 4.00, emittersPerPlant: 2),
    CropProfile(id: 'pomegranate', nameAr: 'رمان', group: CropGroup.fruit, kcInitial: 0.50, kcMidSeason: 0.95, kcLateSeason: 0.70, rootDepthM: 1.20, rowSpacingM: 4.00, plantSpacingM: 3.00, emittersPerPlant: 2),
    CropProfile(id: 'fig', nameAr: 'تين', group: CropGroup.fruit, kcInitial: 0.45, kcMidSeason: 0.85, kcLateSeason: 0.65, rootDepthM: 1.20, rowSpacingM: 4.00, plantSpacingM: 3.00, emittersPerPlant: 2),
    CropProfile(id: 'guava', nameAr: 'جوافة', group: CropGroup.fruit, kcInitial: 0.45, kcMidSeason: 0.95, kcLateSeason: 0.75, rootDepthM: 1.00, rowSpacingM: 4.00, plantSpacingM: 3.00, emittersPerPlant: 2),
    CropProfile(id: 'avocado', nameAr: 'أفوكادو', group: CropGroup.fruit, kcInitial: 0.60, kcMidSeason: 0.95, kcLateSeason: 0.75, rootDepthM: 1.20, rowSpacingM: 5.00, plantSpacingM: 4.00, emittersPerPlant: 2),
    CropProfile(id: 'date-palm', nameAr: 'نخيل بلح', group: CropGroup.palm, kcInitial: 0.90, kcMidSeason: 0.95, kcLateSeason: 0.95, rootDepthM: 1.50, rowSpacingM: 6.00, plantSpacingM: 6.00, emittersPerPlant: 4),
    CropProfile(id: 'oil-palm', nameAr: 'نخيل زيت', group: CropGroup.palm, kcInitial: 1.00, kcMidSeason: 1.00, kcLateSeason: 1.00, rootDepthM: 1.50, rowSpacingM: 8.00, plantSpacingM: 8.00, emittersPerPlant: 4),

    // ── أعشاب وطبية وعطرية ──
    CropProfile(id: 'mint', nameAr: 'نعناع', group: CropGroup.herb, kcInitial: 0.60, kcMidSeason: 1.15, kcLateSeason: 0.90, rootDepthM: 0.40, rowSpacingM: 0.50, plantSpacingM: 0.20),
    CropProfile(id: 'basil', nameAr: 'ريحان', group: CropGroup.herb, kcInitial: 0.60, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 0.40, rowSpacingM: 0.50, plantSpacingM: 0.20),
    CropProfile(id: 'thyme', nameAr: 'زعتر', group: CropGroup.herb, kcInitial: 0.60, kcMidSeason: 1.00, kcLateSeason: 0.90, rootDepthM: 0.40, rowSpacingM: 0.50, plantSpacingM: 0.20),
    CropProfile(id: 'marjoram', nameAr: 'بردقوش', group: CropGroup.herb, kcInitial: 0.60, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 0.40, rowSpacingM: 0.50, plantSpacingM: 0.20),
    CropProfile(id: 'chamomile', nameAr: 'بابونج', group: CropGroup.herb, kcInitial: 0.70, kcMidSeason: 1.05, kcLateSeason: 0.90, rootDepthM: 0.40, rowSpacingM: 0.40, plantSpacingM: 0.10),
    CropProfile(id: 'anise', nameAr: 'ينسون', group: CropGroup.herb, kcInitial: 0.35, kcMidSeason: 1.10, kcLateSeason: 0.40, rootDepthM: 0.50, rowSpacingM: 0.40, plantSpacingM: 0.10),

    // ── أخرى ──
    CropProfile(id: manualId, nameAr: 'محصول آخر (قيم يدوية)', group: CropGroup.other, kcInitial: 0.50, kcMidSeason: 1.00, kcLateSeason: 0.70, rootDepthM: 1.00, rowSpacingM: 1.00, plantSpacingM: 0.50),
  ];

  static CropProfile? byId(String id) {
    for (final crop in all) {
      if (crop.id == id) return crop;
    }
    return null;
  }

  /// بحث بالاسم العربي مع تجاهل التشكيل والألف والهمزة.
  static List<CropProfile> search(String query) {
    final q = _normalize(query);
    if (q.isEmpty) return all;
    return all
        .where((c) => _normalize(c.nameAr).contains(q))
        .toList(growable: false);
  }

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[\u064B-\u065F\u0670]'), '')
      .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .trim();
}

/// نوع التربة: بيحدد سرعة نزول المياه في الأرض (التسرب) وكم المياه اللي
/// الأرض تقدر تحتفظ بيها لكل متر عمق.
class SoilProfile {
  const SoilProfile({
    required this.id,
    required this.nameAr,
    required this.infiltrationMmH,
    required this.availableWaterMmPerM,
  });

  final String id;
  final String nameAr;

  /// معدل التسرب الأساسي (مم/ساعة) - يقارن بمعدل إضافة الشبكة.
  final double infiltrationMmH;

  /// المياه المتاحة للنبات لكل متر عمق تربة (مم/متر).
  final double availableWaterMmPerM;

  static const List<SoilProfile> all = <SoilProfile>[
    SoilProfile(id: 'sand', nameAr: 'رملية', infiltrationMmH: 30, availableWaterMmPerM: 70),
    SoilProfile(id: 'sandy-loam', nameAr: 'طميية رملية', infiltrationMmH: 20, availableWaterMmPerM: 110),
    SoilProfile(id: 'loam', nameAr: 'طميية', infiltrationMmH: 12, availableWaterMmPerM: 160),
    SoilProfile(id: 'silt-loam', nameAr: 'طميية غرينية', infiltrationMmH: 10, availableWaterMmPerM: 170),
    SoilProfile(id: 'clay-loam', nameAr: 'طميية طينية', infiltrationMmH: 8, availableWaterMmPerM: 180),
    SoilProfile(id: 'clay', nameAr: 'طينية ثقيلة', infiltrationMmH: 3, availableWaterMmPerM: 200),
    SoilProfile(id: 'calcareous', nameAr: 'جيرية', infiltrationMmH: 15, availableWaterMmPerM: 120),
    SoilProfile(id: 'saline', nameAr: 'ملحية (تحتاج غسيل)', infiltrationMmH: 6, availableWaterMmPerM: 130),
  ];

  static SoilProfile? byId(String id) {
    for (final soil in all) {
      if (soil.id == id) return soil;
    }
    return null;
  }
}

/// حسابات مبسّطة تربط المحصول والتربة بالحاسبة، مع حدود التشغيل المدعومة.
class IrrigationAgronomy {
  IrrigationAgronomy._();

  /// أكبر مساحة تدعمها الحاسبة (فدان).
  static const double maxAreaFeddan = 1000;

  /// أكبر مساحة بالمتر المربع = 1000 فدان.
  static const double maxAreaM2 = maxAreaFeddan * 4200;

  /// أقصى مدة بين الريات (يوم) لتجنّب فواقد التبخر والإجهاد.
  static const double maxIntervalDays = 21;

  /// نسبة الاستنفاد المسموح من الماء المتاح قبل الرية التالية.
  static const double defaultDepletionFraction = 0.5;

  /// الفترة المقترحة بين الريات (يوم):
  /// (المياه المتاحة لكل متر × عمق الجذور × نسبة الاستنفاد) ÷ الاحتياج الإجمالي.
  ///
  /// ترجع `null` لو أي مدخل غير صالح، وتُقيَّد النتيجة بين يوم واحد و21 يومًا.
  static double? recommendedIntervalDays({
    required CropProfile crop,
    required SoilProfile soil,
    required double etcMmDay,
    required double efficiency,
    double depletionFraction = defaultDepletionFraction,
  }) =>
      intervalDaysForRootDepth(
        rootDepthM: crop.rootDepthM,
        soil: soil,
        etcMmDay: etcMmDay,
        efficiency: efficiency,
        depletionFraction: depletionFraction,
      );

  /// نفس الحساب لكن بعمق جذور يكتبه المستخدم (محصول غير مدرج في الكتالوج).
  static double? intervalDaysForRootDepth({
    required double rootDepthM,
    required SoilProfile soil,
    required double etcMmDay,
    required double efficiency,
    double depletionFraction = defaultDepletionFraction,
  }) {
    if (!etcMmDay.isFinite || etcMmDay <= 0) return null;
    if (!efficiency.isFinite || efficiency <= 0 || efficiency > 1) return null;
    if (!depletionFraction.isFinite ||
        depletionFraction <= 0 ||
        depletionFraction > 1) {
      return null;
    }
    if (!rootDepthM.isFinite || rootDepthM <= 0) return null;
    if (!soil.availableWaterMmPerM.isFinite || soil.availableWaterMmPerM <= 0) {
      return null;
    }
    final gross = etcMmDay / efficiency;
    final usable = soil.availableWaterMmPerM * rootDepthM * depletionFraction;
    final days = usable / gross;
    if (!days.isFinite) return null;
    final clamped = days.clamp(1.0, maxIntervalDays);
    return double.parse(clamped.toStringAsFixed(1));
  }

  /// هل المساحة داخل الحد المدعوم؟
  static bool isAreaSupported(double areaM2) =>
      areaM2.isFinite && areaM2 > 0 && areaM2 <= maxAreaM2 + 1e-6;

  /// وصف عربي مختصر للمساحة بالوحدة المختارة (يستخدم في رسائل التحقق).
  static String maxAreaLabel(String unitLabel) =>
      unitLabel == 'هكتار' ? '420 هكتار' : '1000 فدان';
}

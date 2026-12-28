import 'json_utils.dart';

class XtreamCategory {
  const XtreamCategory({required this.id, required this.name});

  final String id;
  final String name;

  factory XtreamCategory.fromJson(Map<String, dynamic> json) => XtreamCategory(
        id: json['category_id'].toString(),
        name: asText(json['category_name']) ?? 'Senza nome',
      );
}

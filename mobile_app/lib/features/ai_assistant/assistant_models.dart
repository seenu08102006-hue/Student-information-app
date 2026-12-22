import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';

const assistantDisplayName = String.fromEnvironment('AI_DISPLAY_NAME', defaultValue: 'StudentSphere AI');

typedef AiJson = Map<String, dynamic>;
AiJson aiObject(Object? value) => value is Map ? Map<String, dynamic>.from(value) : {};
List<AiJson> aiRows(Object? value) => value is List ? value.whereType<Map>().map(aiObject).toList() : [];

class AssistantContext {
  const AssistantContext({this.goalId, this.day, this.task, this.eventId, this.label, this.mode = 'ask'});
  final String? goalId, label;
  final int? day, task, eventId;
  final String mode;
  bool get hasContext => goalId != null || eventId != null;
  AiJson get data => {
    if (goalId != null) 'goal_id': goalId,
    if (day != null) 'day': day,
    if (task != null) 'task': task,
    if (eventId != null) 'event_id': eventId,
  };
}
const assistantModes = <String, (String, String)>{
  'ask': ('Ask AI', 'ai_assistant'),
  'learn': ('Learn', 'ai_assistant'),
  'coding': ('Coding', 'ai_assistant'),
  'practice': ('Practice', 'ai_practice_generation'),
  'quiz': ('Quiz', 'ai_quiz_generation'),
  'career': ('Career', 'ai_career_recommendations'),
  'research': ('Research', 'ai_research_summary'),
  'opportunity': ('Opportunity', 'ai_opportunity_matching'),
  'news': ('News', 'ai_news_summary'),
  'course': ('Course', 'ai_course_analysis'),
  'progress': ('Progress', 'ai_skill_gap_analysis'),
  'roadmap': ('Roadmap', 'ai_goal_generation'),
};
final assistantConfigProvider = FutureProvider.autoDispose<AiJson>((ref) async {
  final owner = ref.watch(sessionProvider.select((s) => s.user?.id));
  if (owner == null) return {};
  try { return await ref.read(apiProvider).assistantManage('settings'); }
  catch (_) { return {}; } // Older databases and offline access don't break non-AI features.
});

class AssistantUsage {
  const AssistantUsage(this.settings);
  final AiJson settings;
  AiJson get privacy => aiObject(settings['privacy']);
  bool get enabled => settings['enabled'] == true;
  bool get consent => privacy['provider'] != null &&
      privacy['provider'] == settings['configured_provider'] && privacy['adult_confirmed'] == true;
  bool get history => privacy['history'] == true;
  bool get personalization => privacy['personalization'] == true;
  AiJson feature(String mode) => aiRows(settings['features']).firstWhere(
    (f) => f['id'] == assistantModes[mode]?.$2, orElse: () => {});
  bool modeEnabled(String mode) => feature(mode)['enabled'] == true;
  bool canSend(String mode) => enabled && consent && feature(mode)['allowed'] == true &&
      (feature(mode)['remaining'] as num? ?? 0) > 0;
}

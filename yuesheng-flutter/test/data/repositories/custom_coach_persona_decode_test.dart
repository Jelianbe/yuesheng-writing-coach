import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/types/coach_persona.dart';
import 'package:writingcoach/types/teaching_types.dart';

CoachPersona persona(String id, String name) => CoachPersona(
  id: id,
  name: name,
  label: '测试',
  isSystem: false,
  attitudeLevel: AttitudeLevel.gentle,
  systemPromptFragment: '',
);

void main() {
  late AppDatabase db;
  late AppStateRepository repo;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = AppStateRepository(db);
  });
  tearDown(() => db.close());

  test('数组内坏元素被跳过，有效教练与后续保存不丢', () async {
    final raw = jsonEncode([
      persona('a1', '甲').toJson(),
      {'id': 123, 'name': '坏元素'},
      persona('a2', '乙').toJson(),
    ]);
    await repo.setValue('coach_personas_custom', raw);
    expect((await repo.getCustomCoachPersonas()).map((p) => p.id), [
      'a1',
      'a2',
    ]);

    await repo.saveCustomCoachPersona(persona('a3', '丙'));
    expect((await repo.getCustomCoachPersonas()).map((p) => p.id), [
      'a1',
      'a2',
      'a3',
    ]);
  });

  test('顶层损坏时读取抛错且保存不覆写原 KV', () async {
    const raw = '{not-json';
    await repo.setValue('coach_personas_custom', raw);
    await expectLater(
      repo.getCustomCoachPersonas(),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repo.saveCustomCoachPersona(persona('a1', '甲')),
      throwsA(isA<StateError>()),
    );
    expect(await repo.getValue('coach_personas_custom'), raw);
  });

  test('顶层不是数组时保存抛错且不覆写原 KV', () async {
    const raw = '{"id":"a1"}';
    await repo.setValue('coach_personas_custom', raw);
    await expectLater(
      repo.getCustomCoachPersonas(),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      repo.saveCustomCoachPersona(persona('a1', '甲')),
      throwsA(isA<StateError>()),
    );
    expect(await repo.getValue('coach_personas_custom'), raw);
  });

  test('空字符串 KV 视为空列表并可正常保存读取', () async {
    await repo.setValue('coach_personas_custom', '');
    expect(await repo.getCustomCoachPersonas(), isEmpty);

    await repo.saveCustomCoachPersona(persona('a1', '甲'));
    expect((await repo.getCustomCoachPersonas()).map((p) => p.id), ['a1']);
  });

  test('数组内非 Map 元素被跳过且不丢有效元素', () async {
    final raw = jsonEncode([
      persona('a1', '甲').toJson(),
      123,
      null,
      persona('a2', '乙').toJson(),
    ]);
    await repo.setValue('coach_personas_custom', raw);
    expect((await repo.getCustomCoachPersonas()).map((p) => p.id), [
      'a1',
      'a2',
    ]);
  });
}

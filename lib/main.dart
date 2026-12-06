// ─────────────────────────────────────────────
// lib/main.dart : 앱이 켜질 때 가장 먼저 실행되는 파일
//
// 앱을 켜면 main() 함수가 실행되고, 아래 순서로 준비한 뒤 첫 화면을 띄운다.
//   1. Firebase.initializeApp() : Gemini(AI)를 쓰기 위해 Firebase 연결
//   2. Me.load()                : 폰에 저장해 둔 "내 이름" 불러오기
//   3. runApp(NbbangApp())      : 앱 실행
//
// NbbangApp은 앱 전체 색상(테마)을 정하고, 첫 화면으로 PeopleScreen(인원 선택)을 띄운다.
// ─────────────────────────────────────────────

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'firebase_options.dart'; // flutterfire configure 가 자동으로 만들어 주는 파일
import 'screens/people_screen.dart';
import 'services/me.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await Me.load(); // 저장해 둔 내 이름 불러오기
  runApp(const NbbangApp());
}

class NbbangApp extends StatelessWidget {
  const NbbangApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'N빵',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(), // 남색 테마 (lib/theme.dart)
      home: const PeopleScreen(),
    );
  }
}

// assets/rules.json(contracts/rules.json 사본)을 읽어 Rules로 만든다.
import 'package:flutter/services.dart' show rootBundle;

import '../judge/rules.dart';

const rulesAssetPath = 'assets/rules.json';

Future<Rules> loadRules() async => Rules.parse(await rootBundle.loadString(rulesAssetPath));

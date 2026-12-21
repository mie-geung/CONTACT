// 앱이 허용하는 화면 방향.
import 'package:flutter/services.dart';

/// (제안) 디자인(Figma v2)은 세로 화면뿐이라 세로 위쪽 방향만 허용한다.
const List<DeviceOrientation> appOrientations = [DeviceOrientation.portraitUp];

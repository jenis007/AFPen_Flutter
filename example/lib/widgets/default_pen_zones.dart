import 'package:flutter/material.dart';
import 'package:af_pen_flutter/af_pen_flutter.dart';

/// Printed boxes on book 1 / page 21 of this app's paper layout.
/// Add one entry per box; the plugin's [AfPenController] does the
/// hit-testing and emits a [PenSettingEvent] when one is tapped.
const List<PenZone> defaultPenZones = [
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(960, 4403), // top-right
      Offset(937, 4533), // bottom-right
      Offset(732, 4543), // bottom-left
      Offset(753, 4417), // top-left
    ],
    color: Colors.red,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(1224, 4415), // top-right
      Offset(1220, 4518), // bottom-right
      Offset(973, 4530), // bottom-left
      Offset(967, 4423), // top-left
    ],
    color: Colors.green,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(1469, 4410), // top-right
      Offset(1468, 4538), // bottom-right
      Offset(1265, 4525), // bottom-left
      Offset(1266, 4417), // top-left
    ],
    color: Colors.blue,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(1734, 4408), // top-right
      Offset(1745, 4520), // bottom-right
      Offset(1491, 4536), // bottom-left
      Offset(1482, 4411), // top-left
    ],
    color: Colors.black,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(1956, 4416), // top-right
      Offset(1946, 4537), // bottom-right
      Offset(1767, 4529), // bottom-left
      Offset(1748, 4438), // top-left
    ],
    lineLevel: 1,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(2178, 4418), // top-right
      Offset(2141, 4526), // bottom-right
      Offset(1973, 4530), // bottom-left
      Offset(1975, 4423), // top-left
    ],
    lineLevel: 2,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(2379, 4426), // top-right
      Offset(2375, 4525), // bottom-right
      Offset(2193, 4520), // bottom-left
      Offset(2202, 4427), // top-left
    ],
    lineLevel: 3,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(402, 4398), // top-right
      Offset(394, 4555), // bottom-right
      Offset(247, 4552), // bottom-left
      Offset(245, 4395), // top-left
    ],
    action: PenAction.startRecording,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(564, 4399), // top-right
      Offset(557, 4564), // bottom-right
      Offset(419, 4529), // bottom-left
      Offset(421, 4402), // top-left
    ],
    action: PenAction.pauseRecording,
  ),
  PenZone(
    bookNo: 1,
    page: 21,
    polygon: [
      Offset(721, 4391), // top-right
      Offset(730, 4544), // bottom-right
      Offset(580, 4540), // bottom-left
      Offset(585, 4396), // top-left
    ],
    action: PenAction.stopRecording,
  ),
];

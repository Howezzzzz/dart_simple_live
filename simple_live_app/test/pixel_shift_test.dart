import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simple_live_app/app/utils/pixel_shift.dart';

void main() {
  final periodMs = kPixelShiftPeriodMinutes * 60 * 1000;

  group('pixelShiftOffset（防烧屏位移·纯函数）', () {
    test('amplitude<=0 恒为零', () {
      final t = DateTime.fromMillisecondsSinceEpoch(123456789);
      expect(pixelShiftOffset(t, amplitude: 0), Offset.zero);
      expect(pixelShiftOffset(t, amplitude: -5), Offset.zero);
    });

    test('取整像素、幅度有界（硬夹 <= kPixelShiftAmplitude）', () {
      final t = DateTime.fromMillisecondsSinceEpoch(123456789);
      final o = pixelShiftOffset(t, amplitude: 99);
      expect(o.dx, o.dx.roundToDouble());
      expect(o.dy, o.dy.roundToDouble());
      expect(o.dx.abs() <= kPixelShiftAmplitude, isTrue);
      expect(o.dy.abs() <= kPixelShiftAmplitude, isTrue);
    });

    test('确定性：同一时刻同结果', () {
      final t = DateTime.fromMillisecondsSinceEpoch(987654321);
      expect(pixelShiftOffset(t), pixelShiftOffset(t));
    });

    test('周期划分：同一 slot 内恒定', () {
      final base = DateTime.fromMillisecondsSinceEpoch(periodMs * 100 + 1000);
      final same = DateTime.fromMillisecondsSinceEpoch(periodMs * 100 + 60000);
      expect(pixelShiftOffset(base), pixelShiftOffset(same));
    });

    test('8 个周期一圈：k 与 k+8 同相位', () {
      final a = pixelShiftOffset(DateTime.fromMillisecondsSinceEpoch(periodMs * 100));
      final b = pixelShiftOffset(DateTime.fromMillisecondsSinceEpoch(periodMs * 108));
      expect(a, b);
    });

    test('相邻周期确实在挪（位移不同）', () {
      final a = pixelShiftOffset(DateTime.fromMillisecondsSinceEpoch(periodMs * 1));
      final b = pixelShiftOffset(DateTime.fromMillisecondsSinceEpoch(periodMs * 2));
      expect(a, isNot(equals(b)));
    });

    test('8 个位点互不重合（半径≥1 时天然成立）', () {
      final seen = <String>{};
      for (var k = 0; k < kPixelShiftSteps; k++) {
        final o = pixelShiftOffset(DateTime.fromMillisecondsSinceEpoch(periodMs * k));
        seen.add('${o.dx},${o.dy}');
      }
      expect(seen.length, kPixelShiftSteps);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_amount.dart';

void main() {
  test('ceil rounds toward positive infinity', () {
    expect(MiningAmount.readRemainder('7/2').ceil(), 4);
    expect(MiningAmount.readRemainder('-7/2').ceil(), -3);
    expect(MiningAmount.readRemainder('-4/3').ceil(), -1);
    expect(MiningAmount.integer(-4).ceil(), -4);
  });

  test('floor rounds toward negative infinity', () {
    expect(MiningAmount.readRemainder('7/2').floor(), 3);
    expect(MiningAmount.readRemainder('-7/2').floor(), -4);
    expect(MiningAmount.integer(-4).floor(), -4);
  });
}

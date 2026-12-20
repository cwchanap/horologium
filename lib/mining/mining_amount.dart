import 'dart:math' as math;
import 'dart:typed_data';

/// Exact arithmetic for accrual and its persisted remainders, not UI amounts.
final class MiningAmount implements Comparable<MiningAmount> {
  MiningAmount._(this._n, this._d);

  factory MiningAmount._reduced(BigInt n, BigInt d) {
    assert(d != BigInt.zero);
    if (n == BigInt.zero) return zero;
    if (d == _one) return MiningAmount._(n, d);
    if (d.isNegative) return MiningAmount._reduced(-n, -d);
    final gcd = n.gcd(d);
    return MiningAmount._(n ~/ gcd, d ~/ gcd);
  }

  factory MiningAmount.integer(int n) => MiningAmount._(BigInt.from(n), _one);

  factory MiningAmount.decimal(double value) {
    assert(value.isFinite);
    if (value == 0) return zero;
    if (value.abs() <= 0xffffffff && value == value.truncateToDouble()) {
      return MiningAmount.integer(value.toInt());
    }
    return MiningAmount._decimal(value.toString());
  }

  factory MiningAmount._decimal(String text) {
    final parts = text.split('e');
    final digits = parts.first.split('.');
    final fraction = digits.length == 2 ? digits.last : '';
    final n = BigInt.parse(digits.first + fraction);
    final scale =
        fraction.length - (parts.length == 2 ? int.parse(parts.last) : 0);
    return scale < 0
        ? MiningAmount._(n * _ten.pow(-scale), _one)
        : MiningAmount._reduced(n, _ten.pow(scale));
  }

  static final _one = BigInt.one;
  static final _ten = BigInt.from(10);
  static final zero = MiningAmount._(BigInt.zero, _one);
  static final _remainderPattern = RegExp(r'^-?[1-9][0-9]*/[1-9][0-9]*$');

  /// Debug-only count of persisted-remainder parses, so tests can prove
  /// structurally invalid remainders are rejected before BigInt parsing.
  /// Gameplay never reads it, and release assertions strip the increment.
  static int debugRemainderParseCount = 0;

  final BigInt _n;
  final BigInt _d;

  static MiningAmount readRemainder(Object? raw) {
    assert(() {
      debugRemainderParseCount++;
      return true;
    }());
    if (raw is! String || !_remainderPattern.hasMatch(raw)) {
      throw const FormatException('invalid accrual remainder');
    }
    final parts = raw.split('/');
    final n = BigInt.parse(parts.first);
    final d = BigInt.parse(parts.last);
    if (n.gcd(d) != _one || '$n/$d' != raw) {
      throw const FormatException('noncanonical accrual remainder');
    }
    return MiningAmount._(n, d);
  }

  bool get isZero => _n == BigInt.zero;
  bool get isPositive => _n > BigInt.zero;

  MiningAmount operator +(MiningAmount other) => _d == other._d
      ? MiningAmount._reduced(_n + other._n, _d)
      : MiningAmount._reduced(_n * other._d + other._n * _d, _d * other._d);
  MiningAmount operator -(MiningAmount other) => _d == other._d
      ? MiningAmount._reduced(_n - other._n, _d)
      : MiningAmount._reduced(_n * other._d - other._n * _d, _d * other._d);
  MiningAmount operator *(MiningAmount other) =>
      MiningAmount._reduced(_n * other._n, _d * other._d);
  MiningAmount operator /(MiningAmount other) =>
      MiningAmount._reduced(_n * other._d, _d * other._n);

  @override
  int compareTo(MiningAmount other) => _d == other._d
      ? _n.compareTo(other._n)
      : (_n * other._d).compareTo(other._n * _d);

  bool operator <(MiningAmount other) => compareTo(other) < 0;
  bool operator <=(MiningAmount other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is MiningAmount && _n == other._n && _d == other._d;
  @override
  int get hashCode => Object.hash(_n, _d);
  @override
  String toString() => '$_n/$_d';

  int ceil() {
    var quotient = _n ~/ _d;
    if (!_n.isNegative && _n % _d != BigInt.zero) quotient += _one;
    return quotient.toInt();
  }

  BigInt floorBigInt() {
    var quotient = _n ~/ _d;
    if (_n.isNegative && _n % _d != BigInt.zero) quotient -= _one;
    return quotient;
  }

  int floor() => floorBigInt().toInt();

  double toDouble() {
    if (_d == _one && _n.bitLength <= 53) return _n.toDouble();
    if (isZero) return 0;
    final magnitude = _n.abs();
    var exponent = magnitude.bitLength - _d.bitLength;
    if (exponent >= 0
        ? magnitude < (_d << exponent)
        : (magnitude << -exponent) < _d) {
      exponent--;
    }
    final scale = math.max(-1074, exponent - 52);
    final n = scale < 0 ? magnitude << -scale : magnitude;
    final d = scale > 0 ? _d << scale : _d;
    var quotient = n ~/ d;
    final twiceRemainder = (n.remainder(d)) << 1;
    if (twiceRemainder > d || (twiceRemainder == d && quotient.isOdd)) {
      quotient += _one;
    }
    final value = quotient.toDouble() * math.pow(2.0, scale);
    return _n.isNegative ? -value : value;
  }

  /// Do not display an exact positive amount as zero, or partial cargo as full.
  double projectBelow(double upper) {
    final projected = toDouble();
    if (projected == 0 && isPositive) return double.minPositive;
    if (projected < upper) return projected;
    final bits = ByteData(8)..setFloat64(0, upper);
    final low = bits.getUint32(4);
    if (low == 0) {
      bits.setUint32(0, bits.getUint32(0) - 1);
      bits.setUint32(4, 0xffffffff);
    } else {
      bits.setUint32(4, low - 1);
    }
    final below = bits.getFloat64(0);
    return below == 0 && isPositive ? upper : below;
  }
}

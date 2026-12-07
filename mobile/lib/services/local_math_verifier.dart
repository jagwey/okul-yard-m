import 'dart:math' as math;

import '../models/studysync_models.dart';

/// Saf Dart özyinelemeli matematik doğrulayıcısı (dış bağımlılık veya eval olmadan).
class LocalMathVerifier {
  static const List<double> _testPoints = <double>[
    0.37,
    1.13,
    2.41,
    3.19,
    -0.73,
  ];

  static VerificationResult verifyEquivalence(
    String lhs,
    String rhs, {
    String variable = 'x',
  }) {
    final normL = _normalize(lhs);
    final normR = _normalize(rhs);
    if (normL.isEmpty || normR.isEmpty) {
      return VerificationResult(
        expression: lhs,
        expected: rhs,
        verified: false,
        method: 'unverified',
        detail: 'Boş ifade doğrulanamadı.',
      );
    }

    try {
      final tokensL = _tokenize(normL, variable);
      final tokensR = _tokenize(normR, variable);
      final hasVar = tokensL.any((_Tok t) => t.type == _TokType.variable) ||
          tokensR.any((_Tok t) => t.type == _TokType.variable);

      if (!hasVar) {
        final vL = _Parser(tokensL, <String, double>{}).parseExpr();
        final vR = _Parser(tokensR, <String, double>{}).parseExpr();
        final ok = _isClose(vL, vR);
        return VerificationResult(
          expression: lhs,
          expected: rhs,
          verified: ok,
          method: 'dart_numeric',
          detail: ok
              ? 'Sayısal eşitlik doğrulandı (${vL.toStringAsPrecision(6)}).'
              : 'Sayısal değerler uyuşmuyor.',
        );
      }

      var validPoints = 0;
      for (final double pt in _testPoints) {
        final env = <String, double>{variable: pt};
        try {
          final vL = _Parser(tokensL, env).parseExpr();
          final vR = _Parser(tokensR, env).parseExpr();
          if (vL.isNaN || vR.isNaN || vL.isInfinite || vR.isInfinite) {
            continue;
          }
          validPoints++;
          if (!_isClose(vL, vR)) {
            return VerificationResult(
              expression: lhs,
              expected: rhs,
              verified: false,
              method: 'dart_numeric',
              detail: '$variable=$pt noktasında eşit değil.',
            );
          }
        } on StateError {
          continue;
        }
      }

      if (validPoints < 2) {
        return VerificationResult(
          expression: lhs,
          expected: rhs,
          verified: false,
          method: 'unverified',
          detail: 'Yeterli geçerli test noktası bulunamadı.',
        );
      }

      return VerificationResult(
        expression: lhs,
        expected: rhs,
        verified: true,
        method: 'dart_numeric',
        detail: '$validPoints noktada sayısal doğrulama geçti.',
      );
    } on FormatException catch (e) {
      return VerificationResult(
        expression: lhs,
        expected: rhs,
        verified: false,
        method: 'unverified',
        detail: 'İfade reddedildi: ${e.message}',
      );
    }
  }

  static String _normalize(String expr) {
    return expr.trim().replaceAll('**', '^');
  }

  static bool _isClose(double a, double b) {
    final diff = (a - b).abs();
    final tol = math.max(1e-7, 1e-6 * math.max(a.abs(), b.abs()));
    return diff <= tol;
  }

  static List<_Tok> _tokenize(String input, String variable) {
    final out = <_Tok>[];
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      if (ch.trim().isEmpty) {
        i++;
        continue;
      }
      if ('+-*/^()'.contains(ch)) {
        out.add(_Tok(_TokType.symbol, ch));
        i++;
        continue;
      }
      if (_isDigit(ch) || (ch == '.' && i + 1 < input.length && _isDigit(input[i + 1]))) {
        final start = i;
        while (i < input.length && (_isDigit(input[i]) || input[i] == '.')) {
          i++;
        }
        final val = double.tryParse(input.substring(start, i));
        if (val == null) {
          throw const FormatException('Geçersiz sayı');
        }
        out.add(_Tok(_TokType.number, input.substring(start, i), numVal: val));
        continue;
      }
      if (_isAlpha(ch)) {
        final start = i;
        while (i < input.length && (_isAlpha(input[i]) || _isDigit(input[i]) || input[i] == '_')) {
          i++;
        }
        final ident = input.substring(start, i);
        if (ident == variable) {
          out.add(_Tok(_TokType.variable, ident));
        } else if (ident == 'pi' || ident == 'e' || ident == 'tau') {
          final c = ident == 'pi'
              ? math.pi
              : (ident == 'e' ? math.e : math.pi * 2.0);
          out.add(_Tok(_TokType.number, ident, numVal: c));
        } else if (_allowedFuncs.contains(ident)) {
          out.add(_Tok(_TokType.func, ident));
        } else {
          throw FormatException('İzin verilmeyen ifade: $ident');
        }
        continue;
      }
      throw FormatException('Beklenmeyen karakter: $ch');
    }
    return out;
  }

  static bool _isDigit(String c) => c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;
  static bool _isAlpha(String c) {
    final u = c.codeUnitAt(0);
    return (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 95;
  }

  static const Set<String> _allowedFuncs = <String>{
    'sin',
    'cos',
    'tan',
    'asin',
    'acos',
    'atan',
    'exp',
    'log',
    'ln',
    'log10',
    'sqrt',
    'abs',
  };
}

enum _TokType { number, variable, func, symbol }

class _Tok {
  const _Tok(this.type, this.lexeme, {this.numVal});
  final _TokType type;
  final String lexeme;
  final double? numVal;
}

class _Parser {
  _Parser(this.tokens, this.env);

  final List<_Tok> tokens;
  final Map<String, double> env;
  int pos = 0;

  _Tok? get _peek => pos < tokens.length ? tokens[pos] : null;

  double parseExpr() {
    final val = _parseAddSub();
    if (pos != tokens.length) {
      throw const FormatException('Beklenmeyen ek token');
    }
    return val;
  }

  double _parseAddSub() {
    var left = _parseMulDiv();
    while (_peek != null &&
        _peek!.type == _TokType.symbol &&
        (_peek!.lexeme == '+' || _peek!.lexeme == '-')) {
      final op = tokens[pos++].lexeme;
      final right = _parseMulDiv();
      left = op == '+' ? left + right : left - right;
    }
    return left;
  }

  double _parseMulDiv() {
    var left = _parsePow();
    while (_peek != null &&
        _peek!.type == _TokType.symbol &&
        (_peek!.lexeme == '*' || _peek!.lexeme == '/')) {
      final op = tokens[pos++].lexeme;
      final right = _parsePow();
      if (op == '/') {
        if (right == 0) throw StateError('Sıfıra bölme');
        left /= right;
      } else {
        left *= right;
      }
    }
    return left;
  }

  double _parsePow() {
    final base = _parseUnary();
    if (_peek != null && _peek!.type == _TokType.symbol && _peek!.lexeme == '^') {
      pos++;
      final exp = _parsePow();
      return math.pow(base, exp).toDouble();
    }
    return base;
  }

  double _parseUnary() {
    if (_peek != null &&
        _peek!.type == _TokType.symbol &&
        (_peek!.lexeme == '+' || _peek!.lexeme == '-')) {
      final op = tokens[pos++].lexeme;
      final val = _parseUnary();
      return op == '-' ? -val : val;
    }
    return _parsePrimary();
  }

  double _parsePrimary() {
    final tok = _peek;
    if (tok == null) {
      throw const FormatException('Eksik ifade');
    }
    if (tok.type == _TokType.number) {
      pos++;
      return tok.numVal!;
    }
    if (tok.type == _TokType.variable) {
      pos++;
      return env[tok.lexeme] ?? 0.0;
    }
    if (tok.type == _TokType.func) {
      pos++;
      _expectSymbol('(');
      final arg = _parseAddSub();
      _expectSymbol(')');
      return _evalFunc(tok.lexeme, arg);
    }
    if (tok.type == _TokType.symbol && tok.lexeme == '(') {
      pos++;
      final val = _parseAddSub();
      _expectSymbol(')');
      return val;
    }
    throw FormatException('Beklenmeyen token: ${tok.lexeme}');
  }

  void _expectSymbol(String sym) {
    if (_peek == null || _peek!.type != _TokType.symbol || _peek!.lexeme != sym) {
      throw FormatException('"$sym" bekleniyordu');
    }
    pos++;
  }

  double _evalFunc(String name, double arg) {
    switch (name) {
      case 'sin':
        return math.sin(arg);
      case 'cos':
        return math.cos(arg);
      case 'tan':
        return math.tan(arg);
      case 'asin':
        return math.asin(arg);
      case 'acos':
        return math.acos(arg);
      case 'atan':
        return math.atan(arg);
      case 'exp':
        return math.exp(arg);
      case 'log':
      case 'ln':
        if (arg <= 0) throw StateError('Negatif log');
        return math.log(arg);
      case 'log10':
        if (arg <= 0) throw StateError('Negatif log10');
        return math.log(arg) / math.ln10;
      case 'sqrt':
        if (arg < 0) throw StateError('Negatif karekök');
        return math.sqrt(arg);
      case 'abs':
        return arg.abs();
      default:
        throw FormatException('Bilinmeyen fonksiyon: $name');
    }
  }
}

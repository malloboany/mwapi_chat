import 'dart:convert';
import 'dart:math' as math;

import 'chat.dart';

const maxCodeLength = 12000;
const maxCodeOutput = 12000;
const maxInterpreterCells = 20000;

typedef CodeInput = ({
  String code,
  List<String> headers,
  List<List<String>> rows,
});

/// A bounded Python-syntax interpreter. The language has no reflection,
/// host bindings, filesystem, network, process or package access.
CodeRun executePython(CodeInput input) {
  final runtime = _Runtime();
  try {
    if (input.code.trim().isEmpty || input.code.length > maxCodeLength) {
      throw const _PythonError(
        'Supply between 1 and 12000 characters of code.',
      );
    }
    final cells = input.rows.fold(
      input.headers.length,
      (n, row) => n + row.length,
    );
    if (cells > maxInterpreterCells) {
      throw const _PythonError('Table is too large for code execution.');
    }
    runtime.variables['headers'] = List<Object?>.of(input.headers);
    runtime.variables['rows'] = [
      for (final row in input.rows) List<Object?>.of(row),
    ];
    final parser = _Program(input.code);
    final statements = parser.parse();
    Object? result;
    for (final statement in statements) {
      result = statement(runtime);
    }
    return CodeRun(
      input.code,
      runtime.output.toString(),
      result: result == null ? null : runtime.display(result),
    );
  } on _PythonError catch (e) {
    return CodeRun(input.code, runtime.output.toString(), error: e.message);
  } catch (_) {
    return CodeRun(
      input.code,
      runtime.output.toString(),
      error: 'Invalid or unsupported Python syntax or values.',
    );
  }
}

class _PythonError implements Exception {
  const _PythonError(this.message);
  final String message;
}

typedef _Expression = Object? Function(_Runtime);
typedef _Statement = Object? Function(_Runtime);

class _Runtime {
  static const maxItems = maxInterpreterCells;
  static const maxString = 48000;
  final variables = <String, Object?>{};
  final output = StringBuffer();
  final time = Stopwatch()..start();
  int steps = 0;
  int allocated = 0;
  static const maxInteger = 9007199254740991;

  void allocate(int size) {
    allocated += size;
    if (allocated > 6 * 1024 * 1024) {
      throw const _PythonError('Memory budget exceeded.');
    }
  }

  void tick([int amount = 1]) {
    steps += amount;
    if (steps > 100000 || time.elapsedMilliseconds > 2000) {
      throw const _PythonError('Execution limit exceeded.');
    }
  }

  Object? read(String name) {
    tick();
    if (!variables.containsKey(name)) {
      throw _PythonError('Unknown variable: $name');
    }
    return variables[name];
  }

  void assign(String name, Object? value) {
    tick();
    if (variables.length >= 128 && !variables.containsKey(name)) {
      throw const _PythonError('Too many variables.');
    }
    variables[name] = checked(value);
  }

  Object? checked(Object? value) {
    if (value is num &&
        (!value.isFinite ||
            value.abs() > 1e100 ||
            (value is int && (value < -maxInteger || value > maxInteger)))) {
      throw const _PythonError('Numeric result is out of range.');
    }
    if (value is String && value.length > maxString) {
      throw const _PythonError('String size limit exceeded.');
    }
    if (value is List && value.length > maxItems) {
      throw const _PythonError('Collection size limit exceeded.');
    }
    return value;
  }

  bool truth(Object? value) => switch (value) {
    null => false,
    bool value => value,
    num value => value != 0,
    String value => value.isNotEmpty,
    List value => value.isNotEmpty,
    _ => false,
  };

  num number(Object? value) {
    if (value is num) return value;
    throw const _PythonError('Expected a number.');
  }

  int integer(Object? value) {
    final n = number(value);
    if (n.toInt() != n || n.abs() > 1000000000) {
      throw const _PythonError('Expected a bounded integer.');
    }
    return n.toInt();
  }

  List<Object?> items(Object? value) {
    if (value is List) return value.cast<Object?>();
    if (value is String) {
      if (value.length > maxItems) {
        throw const _PythonError('String iteration limit exceeded.');
      }
      allocate(value.length * 16);
      tick(value.length);
      return value.runes.map(String.fromCharCode).toList();
    }
    throw const _PythonError('Expected a list or string.');
  }

  String display(Object? value) {
    // Do not recursively render unbounded or cyclic collections.
    String render(Object? v, int depth) {
      tick();
      if (depth > 12) throw const _PythonError('Value nesting limit exceeded.');
      if (v == null) return 'None';
      if (v is bool) return v ? 'True' : 'False';
      if (v is List) {
        final buffer = StringBuffer('[');
        for (final (index, element) in v.indexed) {
          if (index > 0) buffer.write(', ');
          buffer.write(
            element is String
                ? jsonEncode(element)
                : render(element, depth + 1),
          );
          if (buffer.length > maxCodeOutput) {
            throw const _PythonError('Result size limit exceeded.');
          }
        }
        return '${buffer.toString()}]';
      }
      final text = v.toString();
      if (text.length > maxCodeOutput) {
        throw const _PythonError('Result size limit exceeded.');
      }
      return text;
    }

    return render(value, 0);
  }

  Object? index(Object? value, Object? key) {
    tick();
    final list = items(value);
    var i = integer(key);
    if (i < 0) i += list.length;
    if (i < 0 || i >= list.length) {
      throw const _PythonError('Index out of range.');
    }
    return list[i];
  }

  bool equal(Object? a, Object? b, [int depth = 0]) {
    tick();
    if (depth > 12) throw const _PythonError('Value nesting limit exceeded.');
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!equal(a[i], b[i], depth + 1)) return false;
      }
      return true;
    }
    return a == b;
  }

  Object? binary(String op, Object? a, Object? b) {
    tick();
    if (op == '==') return equal(a, b);
    if (op == '!=') return !equal(a, b);
    if (op == 'in') {
      return b is String && a is String
          ? b.contains(a)
          : items(b).any((v) => equal(a, v));
    }
    if (op == '+' && a is String && b is String) {
      if (a.length + b.length > maxString) {
        throw const _PythonError('String size limit exceeded.');
      }
      allocate((a.length + b.length) * 2);
      return a + b;
    }
    if (op == '+' && a is List && b is List) {
      if (a.length + b.length > maxItems) {
        throw const _PythonError('Collection size limit exceeded.');
      }
      allocate((a.length + b.length) * 8);
      tick(a.length + b.length);
      return [...a, ...b];
    }
    if (op == '*' && (a is String || a is List || b is String || b is List)) {
      final collection = a is String || a is List ? a : b;
      final n = math.max(0, integer(identical(collection, a) ? b : a));
      if (collection is String) {
        if (collection.isEmpty || n == 0) return '';
        if (collection.length * n > maxString) {
          throw const _PythonError('String size limit exceeded.');
        }
        allocate(collection.length * n * 2);
        return collection * n;
      }
      final list = items(collection);
      if (list.length * n > maxItems) {
        throw const _PythonError('Collection size limit exceeded.');
      }
      if (list.isEmpty || n == 0) return <Object?>[];
      allocate(list.length * n * 8);
      tick(list.length * n);
      return [for (var i = 0; i < n; i++) ...list];
    }
    if (a is String &&
        b is String &&
        const {'<', '<=', '>', '>='}.contains(op)) {
      return compare(op, a.compareTo(b));
    }
    final x = number(a), y = number(b);
    if (const {'<', '<=', '>', '>='}.contains(op)) {
      return compare(op, x.compareTo(y));
    }
    if (const {'/', '//', '%'}.contains(op) && y == 0) {
      throw const _PythonError('Division by zero.');
    }
    if (x is int && y is int && const {'+', '-', '*', '//', '%'}.contains(op)) {
      final bx = BigInt.from(x), by = BigInt.from(y);
      final value = switch (op) {
        '+' => bx + by,
        '-' => bx - by,
        '*' => bx * by,
        '//' =>
          bx ~/ by -
              ((bx.remainder(by) != BigInt.zero &&
                      bx.isNegative != by.isNegative)
                  ? BigInt.one
                  : BigInt.zero),
        _ =>
          bx.remainder(by) != BigInt.zero && bx.isNegative != by.isNegative
              ? bx.remainder(by) + by
              : bx.remainder(by),
      };
      if (value.abs() > BigInt.from(maxInteger)) {
        throw const _PythonError('Integer result exceeds exact numeric range.');
      }
      return value.toInt();
    }
    return checked(switch (op) {
      '+' => x + y,
      '-' => x - y,
      '*' => x * y,
      '/' => x / y,
      '//' => number(checked(x / y)).floorToDouble(),
      '%' => x - number(checked(x / y)).floorToDouble() * y,
      '**' => power(x, y),
      _ => throw _PythonError('Unsupported operator: $op'),
    });
  }

  num power(num x, num y) {
    if (x is int && y is int && y >= 0) {
      if (y == 0) return 1;
      if (x == 0 || x == 1) return x;
      if (x == -1) return y.isEven ? 1 : -1;
      if (y > 53) {
        throw const _PythonError('Integer result exceeds exact numeric range.');
      }
      final value = BigInt.from(x).pow(y);
      if (value.abs() > BigInt.from(maxInteger)) {
        throw const _PythonError('Integer result exceeds exact numeric range.');
      }
      return value.toInt();
    }
    return number(checked(math.pow(x.toDouble(), y)));
  }

  bool compare(String op, int value) => switch (op) {
    '<' => value < 0,
    '<=' => value <= 0,
    '>' => value > 0,
    '>=' => value >= 0,
    _ => false,
  };

  Object? call(String name, List<Object?> args) {
    tick();
    void arity(int min, [int? max]) {
      if (args.length < min || args.length > (max ?? min)) {
        throw _PythonError('Invalid number of arguments for $name.');
      }
    }

    List<num> values(Object? value) {
      final list = items(value);
      tick(list.length);
      return list.map(number).toList();
    }

    num total(List<num> nums) =>
        nums.fold<num>(0, (sum, n) => number(binary('+', sum, n)));
    Object? result;
    switch (name) {
      case 'print':
        final line = StringBuffer();
        for (final (i, arg) in args.indexed) {
          if (i > 0) line.write(' ');
          line.write(display(arg));
          if (output.length + line.length + 1 > maxCodeOutput) {
            throw const _PythonError('Output size limit exceeded.');
          }
        }
        output.writeln(line);
        return null;
      case 'range':
        arity(1, 3);
        final start = args.length == 1 ? 0 : integer(args[0]);
        final end = integer(args[args.length == 1 ? 0 : 1]);
        final step = args.length == 3 ? integer(args[2]) : 1;
        if (step == 0) throw const _PythonError('range step cannot be zero.');
        final result = <Object?>[];
        for (var i = start; step > 0 ? i < end : i > end; i += step) {
          tick();
          if (result.length >= maxItems) {
            throw const _PythonError('Range size limit exceeded.');
          }
          allocate(8);
          result.add(i);
        }
        return result;
      case 'len':
        arity(1);
        return items(args[0]).length;
      case 'sum':
        arity(1);
        return total(values(args[0]));
      case 'min':
      case 'max':
        arity(1, 64);
        final nums = args.length == 1 && args[0] is List
            ? values(args[0])
            : args.map(number).toList();
        if (nums.isEmpty) throw const _PythonError('Empty list.');
        return nums.reduce(name == 'min' ? math.min : math.max);
      case 'sorted':
      case 'list':
        arity(1);
        final list = List<Object?>.of(items(args[0]));
        allocate(list.length * 8);
        tick(list.length);
        if (name == 'sorted') {
          list.sort((a, b) {
            tick();
            return a is String && b is String
                ? a.compareTo(b)
                : number(a).compareTo(number(b));
          });
        }
        return list;
      case 'enumerate':
        arity(1);
        final values = items(args[0]);
        allocate(values.length * 40);
        tick(values.length);
        return [
          for (final (i, v) in values.indexed) [i, v],
        ];
      case 'zip':
        arity(2);
        final a = items(args[0]), b = items(args[1]);
        allocate(math.min(a.length, b.length) * 40);
        tick(math.min(a.length, b.length));
        return [
          for (var i = 0; i < math.min(a.length, b.length); i++) [a[i], b[i]],
        ];
      case 'str':
        arity(1);
        return display(args[0]);
      case 'float':
      case 'int':
        arity(1);
        final value = args[0];
        final n = value is String ? num.tryParse(value.trim()) : number(value);
        if (n == null || !n.isFinite) {
          throw const _PythonError('Invalid numeric value.');
        }
        if (name == 'int' && n.abs() > 1000000000000000) {
          throw const _PythonError('Integer conversion limit exceeded.');
        }
        result = name == 'int' ? n.toInt() : n.toDouble();
      case 'abs':
        arity(1);
        result = number(args[0]).abs();
      case 'round':
        arity(1, 2);
        final n = number(args[0]);
        final digits = args.length == 2 ? integer(args[1]) : 0;
        if (digits.abs() > 12 || n.abs() > 1e15) {
          throw const _PythonError('round value is out of range.');
        }
        final factor = math.pow(10, digits);
        final scaled = n * factor;
        final lower = scaled.floorToDouble();
        final rounded = scaled - lower == 0.5
            ? (lower % 2 == 0 ? lower : lower + 1)
            : scaled.roundToDouble();
        result = rounded / factor;
      case 'math.sqrt':
      case 'math.log':
      case 'math.log10':
      case 'math.exp':
      case 'math.sin':
      case 'math.cos':
      case 'math.tan':
      case 'math.floor':
      case 'math.ceil':
        arity(1);
        final n = number(args[0]);
        if ((name.endsWith('floor') || name.endsWith('ceil')) &&
            n.abs() > 1e15) {
          throw const _PythonError('Integer conversion limit exceeded.');
        }
        result = switch (name) {
          'math.sqrt' => math.sqrt(n),
          'math.log' => math.log(n),
          'math.log10' => math.log(n) / math.ln10,
          'math.exp' => math.exp(n),
          'math.sin' => math.sin(n),
          'math.cos' => math.cos(n),
          'math.tan' => math.tan(n),
          'math.floor' => n.floor(),
          _ => n.ceil(),
        };
      case 'math.pow':
        arity(2);
        result = math.pow(number(args[0]).toDouble(), number(args[1]));
      case 'pow':
        arity(2);
        result = power(number(args[0]), number(args[1]));
      case 'statistics.mean':
      case 'statistics.median':
      case 'statistics.stdev':
      case 'statistics.pstdev':
        arity(1);
        final nums = values(args[0]);
        if (nums.isEmpty) throw const _PythonError('Empty list.');
        final mean = total(nums) / nums.length;
        if (name == 'statistics.mean') return checked(mean);
        if (name == 'statistics.median') {
          nums.sort((a, b) {
            tick();
            return a.compareTo(b);
          });
          final i = nums.length ~/ 2;
          return checked(
            nums.length.isOdd ? nums[i] : (nums[i - 1] + nums[i]) / 2,
          );
        }
        final divisor = nums.length - (name == 'statistics.stdev' ? 1 : 0);
        if (divisor <= 0) {
          throw const _PythonError('Insufficient observations.');
        }
        result = math.sqrt(
          nums.fold<num>(0, (sum, n) => sum + math.pow(n - mean, 2)) / divisor,
        );
      default:
        throw _PythonError('Unsupported function: $name');
    }
    return checked(result);
  }
}

class _Line {
  const _Line(this.indent, this.text, this.number);
  final int indent;
  final String text;
  final int number;
}

class _Program {
  _Program(String source) {
    for (final (i, raw)
        in source.replaceAll('\r\n', '\n').split('\n').indexed) {
      if (raw.trim().isEmpty || raw.trimLeft().startsWith('#')) continue;
      if (raw.contains('\t')) {
        throw const _PythonError('Use spaces for indentation.');
      }
      final text = _stripComment(raw.trimLeft()).trimRight();
      if (text.isNotEmpty) {
        lines.add(_Line(raw.length - raw.trimLeft().length, text, i + 1));
      }
    }
  }
  final lines = <_Line>[];
  int position = 0;
  int depth = 0;

  static String _stripComment(String text) {
    String? quote;
    var escaped = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (quote != null) {
        if (ch == '\\') {
          escaped = true;
        } else if (ch == quote) {
          quote = null;
        }
      } else if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '#') {
        return text.substring(0, i);
      }
    }
    return text;
  }

  List<_Statement> parse() {
    final statements = block(0);
    if (position != lines.length) {
      throw const _PythonError('Unexpected indentation.');
    }
    return statements;
  }

  List<_Statement> nested(int parent) {
    if (position >= lines.length || lines[position].indent <= parent) {
      throw const _PythonError('Expected an indented block.');
    }
    return block(lines[position].indent);
  }

  List<_Statement> block(int indent) {
    if (++depth > 24) throw const _PythonError('Block nesting limit exceeded.');
    final statements = <_Statement>[];
    while (position < lines.length && lines[position].indent == indent) {
      final line = lines[position++];
      final text = line.text;
      if (text == 'else:') {
        position--;
        break;
      }
      final forLoop = RegExp(r'^for ([A-Za-z_][A-Za-z0-9_]*) in (.+):$')
          .firstMatch(text);
      if (forLoop != null) {
        final name = forLoop[1]!;
        final iterable = _Parser(forLoop[2]!).parse();
        final body = nested(indent);
        statements.add((r) {
          for (final item in List<Object?>.of(r.items(iterable(r)))) {
            r.tick();
            r.assign(name, item);
            for (final stmt in body) {
              r.tick();
              stmt(r);
            }
          }
          return null;
        });
        continue;
      }
      if (text.startsWith('if ') && text.endsWith(':')) {
        final condition = _Parser(text.substring(3, text.length - 1)).parse();
        final yes = nested(indent);
        List<_Statement> no = [];
        if (position < lines.length &&
            lines[position].indent == indent &&
            lines[position].text == 'else:') {
          position++;
          no = nested(indent);
        }
        statements.add((r) {
          r.tick();
          for (final stmt in r.truth(condition(r)) ? yes : no) {
            r.tick();
            stmt(r);
          }
          return null;
        });
        continue;
      }
      if (text.startsWith('while ') && text.endsWith(':')) {
        final condition = _Parser(text.substring(6, text.length - 1)).parse();
        final body = nested(indent);
        statements.add((r) {
          while (r.truth(condition(r))) {
            r.tick();
            for (final stmt in body) {
              r.tick();
              stmt(r);
            }
          }
          return null;
        });
        continue;
      }
      if (text == 'import math' ||
          text == 'import statistics' ||
          text == 'pass') {
        statements.add((r) {
          r.tick();
          return null;
        });
        continue;
      }
      final assignment = RegExp(
        r'^([A-Za-z_][A-Za-z0-9_]*)\s*(\+=|-=|\*=|/=|=(?!=))\s*(.+)$',
      ).firstMatch(text);
      if (assignment != null) {
        final name = assignment[1]!, op = assignment[2]!;
        final expression = _Parser(assignment[3]!).parse();
        statements.add((r) {
          final value = expression(r);
          r.assign(
            name,
            op == '=' ? value : r.binary(op[0], r.read(name), value),
          );
          return null;
        });
        continue;
      }
      final append = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)\.append\((.*)\)$')
          .firstMatch(text);
      if (append != null) {
        final name = append[1]!, expression = _Parser(append[2]!).parse();
        statements.add((r) {
          final list = r.read(name);
          if (list is! List || list.length >= _Runtime.maxItems) {
            throw const _PythonError('Invalid list append.');
          }
          // Copy on append: values cannot build cyclic object graphs.
          r.allocate((list.length + 1) * 8);
          r.tick(list.length);
          r.assign(name, [...list, expression(r)]);
          return null;
        });
        continue;
      }
      try {
        final expression = _Parser(text).parse();
        statements.add((r) {
          r.tick();
          return expression(r);
        });
      } on _PythonError catch (e) {
        throw _PythonError('Line ${line.number}: ${e.message}');
      }
    }
    depth--;
    return statements;
  }
}

class _Token {
  const _Token(this.kind, this.text);
  final String kind;
  final String text;
}

List<_Token> _lex(String code) {
  final tokens = <_Token>[];
  final identifier = RegExp(r'[A-Za-z_][A-Za-z0-9_]*');
  final number = RegExp(r'(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?');
  var i = 0;
  while (i < code.length) {
    if (tokens.length > 1800) {
      throw const _PythonError('Expression size limit exceeded.');
    }
    final c = code[i];
    if (c == ' ') {
      i++;
      continue;
    }
    if (c == '"' || c == "'") {
      final text = StringBuffer();
      var closed = false;
      i++;
      while (i < code.length) {
        var ch = code[i++];
        if (ch == c) {
          closed = true;
          break;
        }
        if (ch == '\\' && i < code.length) {
          ch = switch (code[i++]) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            '\\' => '\\',
            '"' => '"',
            "'" => "'",
            _ => throw const _PythonError('Unsupported string escape.'),
          };
        }
        text.write(ch);
      }
      if (!closed) throw const _PythonError('Unterminated string.');
      tokens.add(_Token('string', text.toString()));
      continue;
    }
    final n = number.matchAsPrefix(code, i);
    if (n != null) {
      tokens.add(_Token('number', n[0]!));
      i = n.end;
      continue;
    }
    final id = identifier.matchAsPrefix(code, i);
    if (id != null) {
      tokens.add(_Token('id', id[0]!));
      i = id.end;
      continue;
    }
    final two = i + 1 < code.length ? code.substring(i, i + 2) : '';
    if (const {'**', '//', '==', '!=', '<=', '>='}.contains(two)) {
      tokens.add(_Token('op', two));
      i += 2;
      continue;
    }
    if ('+-*/%<>()[],.'.contains(c)) {
      tokens.add(_Token('op', c));
      i++;
      continue;
    }
    throw _PythonError('Unsupported character: $c');
  }
  return [...tokens, const _Token('end', '')];
}

class _Parser {
  _Parser(String code) : tokens = _lex(code);
  final List<_Token> tokens;
  int position = 0, depth = 0;
  _Token get current => tokens[position];
  bool accept(String text) {
    if (current.kind == 'string' || current.text != text) return false;
    position++;
    return true;
  }

  void expect(String text) {
    if (!accept(text)) throw _PythonError('Expected $text.');
  }

  _Expression parse() {
    final expression = expr();
    if (current.kind != 'end') {
      throw _PythonError('Unexpected token: ${current.text}');
    }
    return expression;
  }

  static const precedence = {
    'or': 1,
    'and': 2,
    '==': 4,
    '!=': 4,
    '<': 4,
    '>': 4,
    '<=': 4,
    '>=': 4,
    'in': 4,
    '+': 5,
    '-': 5,
    '*': 6,
    '/': 6,
    '//': 6,
    '%': 6,
    '**': 8,
  };
  _Expression expr([int minimum = 1]) {
    if (++depth > 60) {
      throw const _PythonError('Expression nesting limit exceeded.');
    }
    var left = primary();
    var comparison = false;
    while (current.kind != 'string' &&
        (precedence[current.text] ?? 0) >= minimum) {
      final op = current.text, priority = precedence[current.text]!;
      if (priority == 4) {
        if (comparison) {
          throw const _PythonError('Use separate comparisons joined with and.');
        }
        comparison = true;
      } else if (priority < 4) {
        comparison = false;
      }
      position++;
      final previous = left, right = expr(op == '**' ? priority : priority + 1);
      left = (r) {
        r.tick();
        final a = previous(r);
        if (op == 'and') return r.truth(a) ? right(r) : a;
        if (op == 'or') return r.truth(a) ? a : right(r);
        return r.binary(op, a, right(r));
      };
    }
    depth--;
    return left;
  }

  _Expression primary() {
    if (accept('-')) {
      final value = expr(7);
      return (r) => r.checked(-r.number(value(r)));
    }
    if (accept('+')) {
      final value = expr(7);
      return (r) => r.number(value(r));
    }
    if (accept('not')) {
      final value = expr(3);
      return (r) => !r.truth(value(r));
    }
    _Expression left;
    final token = current;
    if (accept('(')) {
      left = expr();
      expect(')');
    } else if (accept('[')) {
      if (accept(']')) {
        left = (_) => <Object?>[];
      } else {
        final first = expr();
        if (accept('for')) {
          if (current.kind != 'id') {
            throw const _PythonError('Expected comprehension variable.');
          }
          final name = current.text;
          position++;
          expect('in');
          final iterable = expr();
          final filter = accept('if') ? expr() : null;
          expect(']');
          left = (r) {
            final old = r.variables[name],
                existed = r.variables.containsKey(name);
            final list = <Object?>[];
            try {
              for (final item in r.items(iterable(r))) {
                r.tick();
                r.assign(name, item);
                if (filter == null || r.truth(filter(r))) {
                  if (list.length >= _Runtime.maxItems) {
                    throw const _PythonError('Collection size limit exceeded.');
                  }
                  r.allocate(8);
                  list.add(first(r));
                }
              }
            } finally {
              if (existed) {
                r.variables[name] = old;
              } else {
                r.variables.remove(name);
              }
            }
            return list;
          };
        } else {
          final expressions = <_Expression>[first];
          while (accept(',') && current.text != ']') {
            expressions.add(expr());
          }
          expect(']');
          left = (r) {
            r.allocate(expressions.length * 8);
            r.tick(expressions.length);
            return [for (final e in expressions) e(r)];
          };
        }
      }
    } else if (token.kind == 'number') {
      position++;
      final n = num.parse(token.text);
      left = (r) => r.checked(n);
    } else if (token.kind == 'string') {
      position++;
      left = (_) => token.text;
    } else if (token.kind == 'id') {
      position++;
      var name = token.text;
      if (accept('.')) {
        if (current.kind != 'id' || (name != 'math' && name != 'statistics')) {
          throw const _PythonError('Unsupported attribute access.');
        }
        name = '$name.${current.text}';
        position++;
      }
      if (accept('(')) {
        final arguments = <_Expression>[];
        if (!accept(')')) {
          do {
            arguments.add(expr());
          } while (accept(',') && current.text != ')');
          expect(')');
        }
        left = (r) => r.call(name, [for (final arg in arguments) arg(r)]);
      } else {
        final value = switch (name) {
          'True' => true,
          'False' => false,
          'None' => null,
          'math.pi' => math.pi,
          'math.e' => math.e,
          _ => _missing,
        };
        left = identical(value, _missing) ? (r) => r.read(name) : (_) => value;
      }
    } else {
      throw _PythonError('Expected expression near ${token.text}.');
    }
    while (accept('[')) {
      final target = left, key = expr();
      expect(']');
      left = (r) => r.index(target(r), key(r));
    }
    return left;
  }
}

const _missing = Object();

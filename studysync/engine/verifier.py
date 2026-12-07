"""Matematiksel ifade ve ödev çözümü doğrulayıcı (SymPy + güvenli AST sayısal yedek)."""

from __future__ import annotations

import ast
import math
import operator
from typing import Callable

from studysync.models import VerificationResult

_SAFE_BINARY_OPS: dict[type[ast.operator], Callable[[float, float], float]] = {
    ast.Add: operator.add,
    ast.Sub: operator.sub,
    ast.Mult: operator.mul,
    ast.Div: operator.truediv,
    ast.Pow: operator.pow,
}

_SAFE_UNARY_OPS: dict[type[ast.unaryop], Callable[[float], float]] = {
    ast.UAdd: operator.pos,
    ast.USub: operator.neg,
}

_SAFE_FUNCS: dict[str, Callable[[float], float]] = {
    "sin": math.sin,
    "cos": math.cos,
    "tan": math.tan,
    "asin": math.asin,
    "acos": math.acos,
    "atan": math.atan,
    "sinh": math.sinh,
    "cosh": math.cosh,
    "tanh": math.tanh,
    "exp": math.exp,
    "log": math.log,
    "ln": math.log,
    "log10": math.log10,
    "sqrt": math.sqrt,
    "abs": abs,
    "fabs": math.fabs,
}

_SAFE_CONSTANTS: dict[str, float] = {
    "pi": math.pi,
    "e": math.e,
    "tau": math.tau,
}

_TEST_POINTS: tuple[float, ...] = (0.37, 1.13, 2.41, 3.19, -0.73)


class UnsafeExpressionError(ValueError):
    """İzin verilmeyen AST düğümü veya fonksiyon içeren ifade hatası."""


def _normalize_expr(expr: str) -> str:
    return expr.strip().replace("^", "**")


def _validate_ast(node: ast.AST, variable: str) -> set[str]:
    """İfade AST'sini sıkı beyaz listeye göre doğrular; kullanılan değişkenleri döndürür."""
    names_used: set[str] = set()
    for child in ast.walk(node):
        if isinstance(child, ast.Expression):
            continue
        if isinstance(child, ast.Constant):
            if not isinstance(child.value, (int, float)) or isinstance(child.value, bool):
                raise UnsafeExpressionError(f"Desteklenmeyen sabit türü: {type(child.value).__name__}")
            continue
        if isinstance(child, ast.BinOp):
            if type(child.op) not in _SAFE_BINARY_OPS:
                raise UnsafeExpressionError(f"İzin verilmeyen operatör: {type(child.op).__name__}")
            continue
        if isinstance(child, ast.UnaryOp):
            if type(child.op) not in _SAFE_UNARY_OPS:
                raise UnsafeExpressionError(f"İzin verilmeyen tekli operatör: {type(child.op).__name__}")
            continue
        if isinstance(child, ast.Name):
            ident = child.id
            if ident in _SAFE_FUNCS or ident in _SAFE_CONSTANTS or ident == variable:
                if ident == variable:
                    names_used.add(ident)
                continue
            raise UnsafeExpressionError(f"İzin verilmeyen tanımlayıcı: {ident}")
        if isinstance(child, ast.Call):
            if not isinstance(child.func, ast.Name) or child.func.id not in _SAFE_FUNCS:
                raise UnsafeExpressionError("Yalnızca güvenli tek argümanlı matematik fonksiyonlarına izin verilir.")
            if child.keywords or len(child.args) != 1:
                raise UnsafeExpressionError("Fonksiyon çağrıları tam olarak 1 konumsal argüman almalıdır.")
            continue
        if isinstance(child, tuple(_SAFE_BINARY_OPS.keys()) + tuple(_SAFE_UNARY_OPS.keys())):
            continue
        if isinstance(child, ast.Load):
            continue
        raise UnsafeExpressionError(f"Güvenlik ihlali / desteklenmeyen ifade düğümü: {type(child).__name__}")
    return names_used


def _eval_ast(node: ast.AST, env: dict[str, float]) -> float:
    if isinstance(node, ast.Expression):
        return _eval_ast(node.body, env)
    if isinstance(node, ast.Constant):
        return float(node.value)
    if isinstance(node, ast.Name):
        if node.id in _SAFE_CONSTANTS:
            return _SAFE_CONSTANTS[node.id]
        if node.id in env:
            return env[node.id]
        raise UnsafeExpressionError(f"Bilinmeyen değişken: {node.id}")
    if isinstance(node, ast.UnaryOp):
        return _SAFE_UNARY_OPS[type(node.op)](_eval_ast(node.operand, env))
    if isinstance(node, ast.BinOp):
        left = _eval_ast(node.left, env)
        right = _eval_ast(node.right, env)
        if isinstance(node.op, ast.Pow) and abs(right) > 100:
            raise ValueError("Üs sınırı aşıldı.")
        result = _SAFE_BINARY_OPS[type(node.op)](left, right)
        if isinstance(result, complex):
            raise ValueError("Karmaşık sayı sonucu güvenli reel değerlendirmede desteklenmiyor.")
        return float(result)
    if isinstance(node, ast.Call):
        assert isinstance(node.func, ast.Name)
        arg_val = _eval_ast(node.args[0], env)
        return float(_SAFE_FUNCS[node.func.id](arg_val))
    raise UnsafeExpressionError(f"Beklenmeyen AST düğümü: {type(node).__name__}")


class MathVerifier:
    """Ödev çözümlerini SymPy (varsa) veya sıfır bağımlılıklı güvenli AST motoruyla doğrular."""

    @staticmethod
    def verify_equivalence(
        lhs: str,
        rhs: str,
        variable: str = "x",
    ) -> VerificationResult:
        lhs_norm = _normalize_expr(lhs)
        rhs_norm = _normalize_expr(rhs)
        if not lhs_norm or not rhs_norm:
            return VerificationResult(
                expression=lhs,
                expected=rhs,
                verified=False,
                method="unverified",
                detail="Boş ifade doğrulanamadı.",
            )

        try:
            lhs_tree = ast.parse(lhs_norm, mode="eval")
            rhs_tree = ast.parse(rhs_norm, mode="eval")
            vars_lhs = _validate_ast(lhs_tree, variable)
            vars_rhs = _validate_ast(rhs_tree, variable)
        except (SyntaxError, UnsafeExpressionError) as exc:
            return VerificationResult(
                expression=lhs,
                expected=rhs,
                verified=False,
                method="unverified",
                detail=f"İfade reddedildi: {exc}",
            )

        # SymPy kuruluysa önce tam sembolik doğrulama dene
        try:
            import sympy as sp  # type: ignore[import-not-found]

            sym_x = sp.Symbol(variable)
            sym_locals: dict[str, object] = {
                variable: sym_x,
                "pi": sp.pi,
                "e": sp.E,
                "tau": 2 * sp.pi,
                "sin": sp.sin,
                "cos": sp.cos,
                "tan": sp.tan,
                "asin": sp.asin,
                "acos": sp.acos,
                "atan": sp.atan,
                "sinh": sp.sinh,
                "cosh": sp.cosh,
                "tanh": sp.tanh,
                "exp": sp.exp,
                "log": sp.log,
                "ln": sp.log,
                "log10": lambda v: sp.log(v, 10),
                "sqrt": sp.sqrt,
                "abs": sp.Abs,
                "fabs": sp.Abs,
            }
            expr_l = sp.sympify(lhs_norm, locals=sym_locals)
            expr_r = sp.sympify(rhs_norm, locals=sym_locals)
            diff_expr = sp.simplify(expr_l - expr_r)
            is_equal = bool(diff_expr == 0)
            return VerificationResult(
                expression=lhs,
                expected=rhs,
                verified=is_equal,
                method="sympy",
                detail="SymPy sembolik doğrulama başarılı."
                if is_equal
                else f"SymPy farkı sıfır değil: {diff_expr}",
            )
        except ImportError:
            pass
        except Exception as exc:
            return VerificationResult(
                expression=lhs,
                expected=rhs,
                verified=False,
                method="unverified",
                detail=f"SymPy değerlendirme hatası: {exc}",
            )

        # SymPy yoksa güvenli AST sayısal doğrulama
        uses_var = bool(vars_lhs or vars_rhs)
        if not uses_var:
            try:
                val_l = _eval_ast(lhs_tree, {})
                val_r = _eval_ast(rhs_tree, {})
                ok = math.isclose(val_l, val_r, rel_tol=1e-6, abs_tol=1e-7)
                return VerificationResult(
                    expression=lhs,
                    expected=rhs,
                    verified=ok,
                    method="ast_numeric",
                    detail=(
                        f"Sayısal değerler eşit ({val_l:.6g})."
                        if ok
                        else f"Sayısal uyuşmazlık: {val_l:.6g} != {val_r:.6g}"
                    ),
                )
            except (ArithmeticError, ValueError) as exc:
                return VerificationResult(
                    expression=lhs,
                    expected=rhs,
                    verified=False,
                    method="unverified",
                    detail=f"Hesaplama hatası: {exc}",
                )

        valid_points = 0
        for pt in _TEST_POINTS:
            env = {variable: pt}
            try:
                val_l = _eval_ast(lhs_tree, env)
                val_r = _eval_ast(rhs_tree, env)
            except (ArithmeticError, ValueError):
                continue
            valid_points += 1
            if not math.isclose(val_l, val_r, rel_tol=1e-6, abs_tol=1e-7):
                return VerificationResult(
                    expression=lhs,
                    expected=rhs,
                    verified=False,
                    method="ast_numeric",
                    detail=f"{variable}={pt} noktasında eşit değil: {val_l:.6g} != {val_r:.6g}",
                )

        if valid_points < 2:
            return VerificationResult(
                expression=lhs,
                expected=rhs,
                verified=False,
                method="unverified",
                detail="Yeterli geçerli test noktası bulunamadı.",
            )

        return VerificationResult(
            expression=lhs,
            expected=rhs,
            verified=True,
            method="ast_numeric",
            detail=f"{valid_points} test noktasında güvenli AST sayısal doğrulama geçti.",
        )

    @classmethod
    def verify_homework_checks(
        cls,
        checks: list[tuple[str, str]],
        variable: str = "x",
    ) -> list[VerificationResult]:
        """Birden çok (lhs, rhs) ödev kontrolünü toplu doğrular."""
        return [cls.verify_equivalence(lhs, rhs, variable=variable) for lhs, rhs in checks]

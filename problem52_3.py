def solve(k):
    # 並べ替えなら数字の和が等しいので x ≡ 2x (mod 9)、つまり x は 9 の倍数
    d = 1
    while True:
        # kx が x と同じ桁数になる範囲だけを調べる
        lo = 10 ** (d - 1)
        hi = (10 ** d - 1) // k
        start = (lo + 8) // 9 * 9
        for x in range(start, hi + 1, 9):
            key = sorted(str(x))
            if all(sorted(str(m * x)) == key for m in range(k, 1, -1)):
                return x
        d += 1


def test_example():
    b = solve(2)
    expected = 125874
    assert b == expected
    b = solve(3)
    expected = 142857
    assert b == expected


def test_tema():
    b = solve(6)
    expected = 142857
    assert b == expected


if __name__ == "__main__":
    import time

    start = time.perf_counter()
    answer = solve(6)
    elapsed_ms = (time.perf_counter() - start) * 1000
    print(f"答え: {answer}")
    print(f"実行時間: {elapsed_ms:.3f} ミリ秒")

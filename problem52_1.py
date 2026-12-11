def solve(k):
    x = 1
    while True:
        key = sorted(str(x))
        if all(sorted(str(m * x)) == key for m in range(2, k + 1)):
            return x
        x += 1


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

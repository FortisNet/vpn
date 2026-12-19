package io.fortisnet.vpn

/** The issuer only accepts requests in the final five minutes. */
internal object RenewalPolicy {
    fun next(left: Long, spread: Long = kotlin.random.Random.nextLong(31)): Long =
        if (left <= 0) 0 else (left - 285 + spread.coerceIn(0, 30)).coerceAtLeast(1)

    fun retry(attempt: Int, spread: Long = kotlin.random.Random.nextLong(4)) =
        (5L shl attempt.coerceIn(0, 3)) + spread.coerceIn(0, 3)
}

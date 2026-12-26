package io.fortisnet.vpn

/** The issuer only accepts requests in the final five minutes. */
internal object RenewalPolicy {
    fun next(left: Long, spread: Long = kotlin.random.Random.nextLong(31)): Long =
        if (left <= 0) 0 else (left - 285 + spread.coerceIn(0, 30)).coerceAtLeast(1)

    /** [left] keeps the last waits short enough for another attempt before
     * the profile expires. */
    fun retry(attempt: Int, spread: Long = kotlin.random.Random.nextLong(4), left: Long = Long.MAX_VALUE) =
        ((5L shl attempt.coerceIn(0, 3)) + spread.coerceIn(0, 3)).coerceAtMost((left / 3).coerceAtLeast(5))
}

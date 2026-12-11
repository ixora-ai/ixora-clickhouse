-- Generate the web events inside ClickHouse, with no download.
--
-- Each of 1,200,000 visits (sessions) gets one to six page views, and some
-- go on to add to cart, check out and buy. Every random choice is
-- cityHash64(session number, salt), a fixed hash, so each setup loads the
-- same rows and an agent's answer can be checked against a direct query.
-- numbers(N) is a table function that returns the rows 0 to N-1, and
-- ARRAY JOIN turns each visit's array of events into one row per event.
--
-- Visits grow over the 91 days (more in November than in September),
-- conversion differs by referrer and device, and pages load slower on mobile.
INSERT INTO analytics.events
SELECT
    start + toIntervalSecond(ev.2 * 45 + cityHash64(s, ev.2, 7) % 45) AS event_time,
    ev.1 AS event_type,
    user_id,
    toUInt32(s + 1) AS session_id,
    multiIf(ev.1 = 'page_view', pages[1 + cityHash64(s, ev.2, 8) % length(pages)],
            ev.1 = 'add_to_cart', '/cart',
            ev.1 = 'checkout', '/checkout',
            '/checkout/complete') AS page,
    country,
    device,
    referrer,
    if(ev.1 = 'purchase', toDecimal64(20 + (cityHash64(s, 9) % 18000) / 100, 2), toDecimal64(0, 2)) AS revenue,
    toUInt32((120 + cityHash64(s, ev.2, 10) % 500 + pow(cityHash64(s, ev.2, 11) % 100, 2) / 5)
             * multiIf(device = 'mobile', 1.7, device = 'tablet', 1.3, 1.0)
             * if(page IN ('/checkout', '/product'), 1.4, 1.0)) AS duration_ms
FROM
(
    SELECT
        number AS s,
        ['/', '/', '/product', '/product', '/product', '/pricing', '/docs', '/blog', '/search', '/about'] AS pages,
        toUInt32(1 + cityHash64(number, 1) % 150000) AS user_id,
        -- sqrt() of a uniform value puts more visits late in the range.
        toDateTime('2026-09-01 00:00:00', 'UTC')
            + toIntervalSecond(toUInt32((7862400 - 900) * sqrt((cityHash64(number, 2) % 1000000) / 1000000))) AS start,
        ['US', 'US', 'US', 'US', 'DE', 'DE', 'GB', 'GB', 'IN', 'BR', 'FR', 'JP', 'CA', 'AU', 'NL'][1 + cityHash64(number, 12) % 15] AS country,
        ['desktop', 'desktop', 'desktop', 'mobile', 'mobile', 'mobile', 'mobile', 'tablet'][1 + cityHash64(number, 13) % 8] AS device,
        ['direct', 'direct', 'search', 'search', 'search', 'social', 'social', 'email', 'ads', 'ads'][1 + cityHash64(number, 14) % 10] AS referrer,
        1 + cityHash64(number, 3) % 6 AS views,
        cityHash64(number, 4) % 100 < multiIf(referrer = 'email', 32, referrer = 'ads', 26, referrer = 'search', 22, referrer = 'direct', 20, 12) AS cart,
        cart AND cityHash64(number, 5) % 100 < 55 AS checkout,
        checkout AND cityHash64(number, 6) % 100 < if(device = 'mobile', 58, 76) AS purchased,
        arrayConcat(
            arrayMap(i -> ('page_view', toUInt32(i)), range(views)),
            if(cart, [('add_to_cart', toUInt32(views))], CAST([], 'Array(Tuple(String, UInt32))')),
            if(checkout, [('checkout', toUInt32(views + 1))], CAST([], 'Array(Tuple(String, UInt32))')),
            if(purchased, [('purchase', toUInt32(views + 2))], CAST([], 'Array(Tuple(String, UInt32))'))
        ) AS evs
    FROM numbers(1200000)
)
ARRAY JOIN evs AS ev;

<?php
/**
 * Loaded with `wp --require` on single-site migrate pull/push. WP Migrate's
 * default find/replace covers only the plain //host form of the source URL;
 * this adds its %2F%2F-encoded form (WPBakery link fields and other plugins
 * store URLs urlencoded) and, when WPMDB_WWW_TWIN=1, the www/non-www twin.
 *
 * A filter rather than --find/--replace: passing any --find makes WP Migrate
 * drop its default domain and path pairs. Pairs are built locally and sent to
 * the remote, so this covers pulls as well as pushes.
 */

if (!defined('WP_CLI') || !WP_CLI) {
    return;
}

WP_CLI::add_wp_hook('wpmdb_find_and_replace', function ($pairs) {
    $www = getenv('WPMDB_WWW_TWIN') === '1';
    $encode = function ($url) {
        return str_replace('/', '%2F', $url);
    };

    $out = [];
    foreach ($pairs as $find => $replace) {
        $out[$find] = $replace;
        if (strpos($find, '//') !== 0) {
            continue;
        }
        $finds = [$find];
        if ($www) {
            $finds[] = strpos($find, '//www.') === 0 ? '//' . substr($find, 6) : '//www.' . substr($find, 2);
        }
        foreach ($finds as $f) {
            $out += [$f => $replace];
        }
        foreach ($finds as $f) {
            $out += [$encode($f) => $encode($replace)];
        }
    }

    foreach ($out as $find => $replace) {
        if (!isset($pairs[$find])) {
            WP_CLI::log("Also replacing: $find -> $replace");
        }
    }

    return $out;
});

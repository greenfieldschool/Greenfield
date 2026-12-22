/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: true,
  // These packages ship code that Safari 12 (the old iPad at the security post) can't read, which crashed the sign-in
  // pages. Next rewrites them for older browsers like the rest of the site. See .claude/skills/old-devices.
  transpilePackages: [
    "lenis",
    "@supabase/ssr",
    "@supabase/supabase-js",
    "@supabase/auth-js",
    "@supabase/functions-js",
    "@supabase/postgrest-js",
    "@supabase/realtime-js",
    "@supabase/storage-js",
    "iceberg-js",
    "cookie"
  ],
  webpack(config) {
    // Next's saved build cache (kept by Vercel between deploys too) doesn't notice a change to the list above and keeps
    // the unreadable code. Change this number whenever the list changes.
    if (config.cache && typeof config.cache === "object") config.cache.version = `${config.cache.version}|packages-1`;
    return config;
  },
  images: {
    remotePatterns: [
      {
        protocol: "https",
        hostname: "sxujllqkkrwkqslmbgpc.supabase.co",
        pathname: "/storage/v1/object/public/**"
      }
    ]
  }
};

module.exports = nextConfig;

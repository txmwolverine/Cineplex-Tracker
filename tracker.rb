#!/usr/bin/env ruby
# Unified Movie Tracker for Star Cineplex & Jamuna Blockbuster
# Zero external dependencies (works on macOS system Ruby 2.6+ and Ubuntu).

require "net/http"
require "uri"
require "json"
require "cgi"
require "rexml/document"
require "time"
require "fileutils"

SCRIPT_DIR = File.expand_path(__dir__)
WATCHLIST_FILE = File.join(SCRIPT_DIR, "watchlist.txt")
SOCIAL_FEEDS_FILE = File.join(SCRIPT_DIR, "social_feeds.txt")
TELEGRAM_ENV_FILE = File.join(SCRIPT_DIR, "telegram.env")
ALERTED_FILE = File.join(SCRIPT_DIR, ".alerted_movies.json")
LOG_FILE = File.join(SCRIPT_DIR, "tracker.log")

USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

def load_env_file(path)
  return unless File.exist?(path)

  File.readlines(path, encoding: "UTF-8").each do |line|
    line = line.strip
    next if line.empty? || line.start_with?("#")
    if line =~ /\A([A-Za-z_][A-Za-z0-9_]*)=(.*)\z/
      key = Regexp.last_match(1)
      val = Regexp.last_match(2).strip
      val = val[1..-2] if (val.start_with?('"') && val.end_with?('"')) || (val.start_with?("'") && val.end_with?("'"))
      ENV[key] ||= val
    end
  end
end

def http_get(url, limit = 5)
  raise "Too many redirects" if limit <= 0

  uri = URI.parse(url)
  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = (uri.scheme == "https")
  http.open_timeout = 12
  http.read_timeout = 20

  req = Net::HTTP::Get.new(uri.request_uri)
  req["User-Agent"] = USER_AGENT
  req["Accept"] = "application/json, text/html, application/xhtml+xml, application/xml;q=0.9, */*;q=0.8"

  res = http.request(req)
  case res
  when Net::HTTPRedirection
    location = res["location"]
    new_url = URI.join(url, location).to_s
    http_get(new_url, limit - 1)
  when Net::HTTPSuccess
    body = res.body.force_encoding("UTF-8")
    if body =~ /Just a moment\.\.\.|cf-browser-verification|Attention Required!\s*\|\s*Cloudflare/i
      raise "HTTP #{res.code} blocked by anti-bot challenge for #{url}"
    end
    body
  else
    raise "HTTP #{res.code} for #{url}"
  end
end

def fetch_starcineplex
  movies = []
  seen_ids = {}

  [
    ["on-sale", "now_showing"],
    ["coming-soon", "coming_soon"]
  ].each do |listing, default_status|
    raw = http_get("https://api.kichole.com/catalog/api/movies?listing=#{listing}")
    data = JSON.parse(raw)
    next unless data.is_a?(Array)

    data.each do |m|
      id = m["id"].to_s
      next if id.empty? || seen_ids[id]
      seen_ids[id] = true

      title_obj = m["title"].is_a?(Hash) ? m["title"] : {}
      title = (title_obj["en"] || title_obj["bn"] || m["slug"] || "Untitled").to_s.strip
      slug = m["slug"].to_s.strip
      is_now = m["isNowShowing"] == true
      status = is_now ? "now_showing" : default_status

      movies << {
        "id" => "sc:#{id}",
        "cinema" => "Star Cineplex",
        "cinemaSlug" => "starcineplex",
        "title" => title,
        "status" => status,
        "formats" => Array(m["formats"]).map(&:to_s),
        "releaseDate" => m["localReleaseDate"] || m["releaseDate"],
        "posterUrl" => m["posterUrl"],
        "url" => slug.empty? ? "https://starcineplex.com/movies" : "https://starcineplex.com/movies/#{slug}",
        "bookingUrl" => slug.empty? ? "https://starcineplex.com/showtimes" : "https://starcineplex.com/movies/#{slug}"
      }
    end
  end

  raise "No movies returned from Star Cineplex API" if movies.empty?

  { "cinema" => "Star Cineplex", "ok" => true, "movies" => movies }
rescue StandardError => e
  { "cinema" => "Star Cineplex", "ok" => false, "error" => e.message, "movies" => [] }
end

def parse_blockbuster_cards(html, status)
  movies = []
  seen = {}

  html.scan(/<a\b[^>]*href="(\/Movies\/Details\/([^"]+))"[^>]*>(.*?)<\/a>/m).each do |href, id, inner|
    next if seen[id]
    seen[id] = true

    img = inner[/<img[^>]+src="([^"]+)"/i, 1]
    poster_url = img ? (img.start_with?("http") ? img : "https://blockbusterbd.com#{img}") : nil

    text_clean = CGI.unescapeHTML(inner.gsub(/<[^>]+>/, "\n"))
    lines = text_clean.lines.map { |l| l.strip.gsub(/\s+/, " ") }.reject(&:empty?)
    # Typical card lines: ["2D", "PG-13", "Title", "৳800", "Details →"]
    formats = lines.select { |l| l =~ /\A(2D|3D|IMAX|4DX)\z/i }
    price = lines.find { |l| l.include?("৳") }
    filtered = lines.reject do |l|
      l =~ /\A(2D|3D|IMAX|4DX)\z/i ||
        l =~ /\A(PG|PG-13|R|G|U|UA|A|Not Rated)\z/i ||
        l.include?("৳") ||
        l =~ /\ADetails/i
    end
    title = filtered.first || "Movie #{id}"

    movies << {
      "id" => "bb:#{id}",
      "cinema" => "Jamuna Blockbuster",
      "cinemaSlug" => "blockbuster",
      "title" => title,
      "status" => status,
      "formats" => formats,
      "price" => price,
      "posterUrl" => poster_url,
      "url" => "https://blockbusterbd.com#{href}",
      "bookingUrl" => "https://blockbusterbd.com/Booking/Classic/#{id}"
    }
  end

  movies
end

def fetch_blockbuster
  now_html = http_get("https://blockbusterbd.com/Movies")
  movies = parse_blockbuster_cards(now_html, "now_showing")

  begin
    up_html = http_get("https://blockbusterbd.com/Movies/Upcoming")
    up_movies = parse_blockbuster_cards(up_html, "coming_soon")
    existing = movies.map { |m| m["id"] }
    up_movies.each { |m| movies << m unless existing.include?(m["id"]) }
  rescue StandardError
    # Upcoming page is optional if it fails
  end

  raise "No movie cards found on Jamuna Blockbuster (possible block or layout change)" if movies.empty?

  { "cinema" => "Jamuna Blockbuster", "ok" => true, "movies" => movies }
rescue StandardError => e
  { "cinema" => "Jamuna Blockbuster", "ok" => false, "error" => e.message, "movies" => [] }
end

def load_list_file(path, env_var, defaults = [])
  if ENV[env_var] && !ENV[env_var].strip.empty?
    return ENV[env_var].split(",").map(&:strip).reject(&:empty?)
  end
  if File.exist?(path)
    items = File.readlines(path, encoding: "UTF-8").map(&:strip).reject { |l| l.empty? || l.start_with?("#") }
    return items unless items.empty?
  end
  defaults
end

def fetch_social_feeds(feed_urls)
  posts = []
  errors = []

  feed_urls.each do |url|
    begin
      xml = http_get(url)
      doc = REXML::Document.new(xml)
      # Support RSS <item> and Atom <entry>
      doc.elements.each("//item") do |item|
        title = item.elements["title"]&.text.to_s.strip
        desc = item.elements["description"]&.text.to_s.gsub(/<[^>]+>/, " ").gsub(/\s+/, " ").strip
        link = item.elements["link"]&.text.to_s.strip
        pub = item.elements["pubDate"]&.text.to_s.strip
        posts << { "source" => url, "title" => title, "summary" => desc[0..280], "link" => link, "publishedAt" => pub }
      end
      doc.elements.each("//entry") do |entry|
        title = entry.elements["title"]&.text.to_s.strip
        desc = (entry.elements["summary"]&.text || entry.elements["content"]&.text).to_s.gsub(/<[^>]+>/, " ").gsub(/\s+/, " ").strip
        link_el = entry.elements["link"]
        link = link_el ? (link_el.attributes["href"] || link_el.text).to_s.strip : ""
        pub = (entry.elements["updated"]&.text || entry.elements["published"]&.text).to_s.strip
        posts << { "source" => url, "title" => title, "summary" => desc[0..280], "link" => link, "publishedAt" => pub }
      end
    rescue StandardError => e
      errors << { "url" => url, "error" => e.message }
    end
  end

  { "posts" => posts.first(30), "errors" => errors }
end

def normalize_query(q)
  q.to_s.downcase.gsub(/[^a-z0-9\s]/, " ").gsub(/\s+/, " ").strip
end

def matches_query?(text, query)
  nq = normalize_query(query)
  nt = normalize_query(text)
  return false if nq.empty? || nt.empty?
  return true if nt.include?(nq)

  # Also match if all significant words (>=3 chars) appear
  words = nq.split.select { |w| w.length >= 3 }
  return false if words.empty?
  words.all? { |w| nt.include?(w) }
end

def send_telegram(text)
  token = ENV["TELEGRAM_BOT_TOKEN"].to_s.strip
  chat_id = ENV["TELEGRAM_CHAT_ID"].to_s.strip
  return false if token.empty? || chat_id.empty?

  uri = URI.parse("https://api.telegram.org/bot#{token}/sendMessage")
  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = true
  http.open_timeout = 10
  http.read_timeout = 15

  req = Net::HTTP::Post.new(uri.request_uri)
  req.set_form_data(
    "chat_id" => chat_id,
    "text" => text,
    "disable_web_page_preview" => "false"
  )
  res = http.request(req)
  res.is_a?(Net::HTTPSuccess)
rescue StandardError
  false
end

def send_macos_notification(title, message)
  return unless RUBY_PLATFORM.include?("darwin")

  system(
    "osascript",
    "-e", "on run argv",
    "-e", 'display notification (item 1 of argv) with title (item 2 of argv) sound name "Glass"',
    "-e", "end run",
    message,
    title
  )
end

def log_line(msg)
  ts = Time.now.strftime("%Y-%m-%d %H:%M:%S")
  line = "[#{ts}] #{msg}"
  puts line
  File.open(LOG_FILE, "a", encoding: "UTF-8") { |f| f.puts(line) }
rescue StandardError
  # ignore log write failure in read-only environments
end

def collect_snapshot(watchlist = nil, feed_urls = nil)
  watchlist ||= load_list_file(WATCHLIST_FILE, "WATCH_MOVIES", ["Avengers: Doomsday"])
  feed_urls ||= load_list_file(SOCIAL_FEEDS_FILE, "SOCIAL_FEED_URLS", [])

  sc = fetch_starcineplex
  bb = fetch_blockbuster
  all_movies = sc["movies"] + bb["movies"]
  social = fetch_social_feeds(feed_urls)

  matches = watchlist.map do |query|
    now_hits = all_movies.select { |m| m["status"] == "now_showing" && matches_query?(m["title"], query) }
    soon_hits = all_movies.select { |m| m["status"] != "now_showing" && matches_query?(m["title"], query) }
    social_hits = social["posts"].select { |p| matches_query?("#{p['title']} #{p['summary']}", query) }

    {
      "query" => query,
      "nowShowing" => now_hits,
      "comingSoon" => soon_hits,
      "socialHits" => social_hits
    }
  end

  {
    "checkedAt" => Time.now.utc.iso8601,
    "watchlist" => watchlist,
    "socialFeeds" => feed_urls,
    "sources" => [
      { "cinema" => sc["cinema"], "ok" => sc["ok"], "error" => sc["error"], "count" => sc["movies"].size },
      { "cinema" => bb["cinema"], "ok" => bb["ok"], "error" => bb["error"], "count" => bb["movies"].size }
    ],
    "movies" => all_movies,
    "social" => social,
    "matches" => matches
  }
end

def block_like_error?(err)
  err.to_s =~ /HTTP (401|403|429|503)\b|blocked|anti-bot|Cloudflare|forbidden|too many requests/i
end

def check_source_health(snapshot, alerted, notify_mode)
  new_alerts = 0
  sources = snapshot["sources"].map { |s| [s["cinema"], s["ok"], s["error"]] }

  snapshot["socialFeeds"].each do |feed_url|
    err = snapshot["social"]["errors"].find { |e| e["url"] == feed_url }
    sources << ["Social Feed (#{URI.parse(feed_url).host rescue feed_url})", err.nil?, err && err["error"]]
  end

  sources.each do |name, ok, error|
    err_key = "err:#{name}"
    fail_key = "failcount:#{name}"

    if ok
      if alerted.delete(err_key) && notify_mode
        msg = "✅ RECOVERED: #{name} is reachable again."
        log_line("RECOVERED: #{name}")
        send_macos_notification("#{name} Recovered", "Tracker connection is working again.")
        send_telegram(msg)
      end
      alerted.delete(fail_key)
      next
    end

    count = alerted[fail_key].to_i + 1
    alerted[fail_key] = count
    is_block = block_like_error?(error)
    log_line("SOURCE ERROR (#{name}, attempt #{count}): #{error}")

    # Alert immediately on HTTP block/rate-limit codes, or after 2 consecutive failures for transient errors
    next if alerted[err_key] || (!is_block && count < 2)

    title = is_block ? "⚠️ IP BLOCKED / RATE LIMITED: #{name}" : "⚠️ TRACKER ERROR: #{name}"
    msg = "#{title}\nReason: #{error}\n(Consider switching Mac interval from 2 min back to 5-10 min if blocked.)"
    if notify_mode
      send_macos_notification(title, error.to_s)
      send_telegram(msg)
    end
    alerted[err_key] = Time.now.utc.iso8601
    new_alerts += 1
  end

  new_alerts
end

if __FILE__ == $PROGRAM_NAME
  load_env_file(TELEGRAM_ENV_FILE)

  json_mode = ARGV.include?("--json")
  notify_mode = ARGV.include?("--notify")
  test_notify = ARGV.include?("--test-notify")

  if test_notify
    ok_tg = send_telegram("🎬 Movie Tracker Test: Notifications are working for Star Cineplex & Jamuna Blockbuster!")
    send_macos_notification("Movie Tracker (Test)", "Notifications are working!")
    log_line("Test notification sent (telegram=#{ok_tg}).")
    exit 0
  end

  snapshot = collect_snapshot

  if json_mode
    puts JSON.pretty_generate(snapshot)
    exit 0
  end

  alerted = File.exist?(ALERTED_FILE) ? (JSON.parse(File.read(ALERTED_FILE)) rescue {}) : {}
  original_alerted = alerted.dup
  new_alerts = check_source_health(snapshot, alerted, notify_mode)

  snapshot["matches"].each do |m|
    query = m["query"]
    m["nowShowing"].each do |hit|
      key = "now:#{hit['id']}:#{normalize_query(query)}"
      next if alerted[key]

      msg = "🎟️ TICKETS LIVE: #{hit['title']} at #{hit['cinema']}!\nBook now: #{hit['bookingUrl']}"
      log_line("FOUND NOW SHOWING: #{hit['title']} at #{hit['cinema']} (#{hit['bookingUrl']})")
      if notify_mode
        send_macos_notification("#{hit['title']} — Tickets LIVE!", "#{hit['cinema']}: #{hit['bookingUrl']}")
        send_telegram(msg)
      end
      alerted[key] = Time.now.utc.iso8601
      new_alerts += 1
    end

    m["comingSoon"].each do |hit|
      key = "soon:#{hit['id']}:#{normalize_query(query)}"
      next if alerted[key]

      release_info = hit["releaseDate"] ? " (Release: #{hit['releaseDate']})" : ""
      msg = "🎬 COMING SOON: #{hit['title']} listed at #{hit['cinema']}#{release_info}!\nDetails: #{hit['url']}"
      log_line("FOUND COMING SOON: #{hit['title']} at #{hit['cinema']} (#{hit['url']})")
      if notify_mode
        send_macos_notification("#{hit['title']} — Coming Soon!", "#{hit['cinema']}#{release_info}")
        send_telegram(msg)
      end
      alerted[key] = Time.now.utc.iso8601
      new_alerts += 1
    end

    m["socialHits"].each do |post|
      key = "social:#{post['link']}:#{normalize_query(query)}"
      next if post["link"].to_s.empty? || alerted[key]

      msg = "📣 Social Announcement for #{query}:\n#{post['title']}\n#{post['link']}"
      log_line("SOCIAL MATCH: #{query} -> #{post['title']} (#{post['link']})")
      if notify_mode
        send_telegram(msg)
      end
      alerted[key] = Time.now.utc.iso8601
      new_alerts += 1
    end
  end

  if alerted != original_alerted && notify_mode
    File.write(ALERTED_FILE, JSON.pretty_generate(alerted))
  end

  if new_alerts == 0
    total = snapshot["movies"].size
    log_line("Checked #{total} movies across Star Cineplex & Jamuna Blockbuster. No new matches.")
  end
end

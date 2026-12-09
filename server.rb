#!/usr/bin/env ruby
# Local Web Dashboard Server for Star Cineplex & Jamuna Blockbuster Movie Tracker

require "webrick"
require "json"
require_relative "tracker"

load_env_file(TELEGRAM_ENV_FILE)

PORT = (ENV["PORT"] || 8765).to_i
PUBLIC_DIR = File.join(SCRIPT_DIR, "public")

server = WEBrick::HTTPServer.new(
  Port: PORT,
  BindAddress: "127.0.0.1",
  Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN),
  AccessLog: []
)

def json_response(res, status, data)
  res.status = status
  res["Content-Type"] = "application/json; charset=utf-8"
  res.body = JSON.generate(data)
end

def read_raw_list(path)
  return [] unless File.exist?(path)

  File.readlines(path, encoding: "UTF-8").map(&:strip).reject { |l| l.empty? || l.start_with?("#") }
end

def write_raw_list(path, header, items)
  content = "#{header.strip}\n"
  items.uniq.each { |i| content << "#{i}\n" }
  File.write(path, content, encoding: "UTF-8")
end

server.mount_proc "/" do |req, res|
  if req.path == "/" || req.path == "/index.html"
    index_path = File.join(PUBLIC_DIR, "index.html")
    if File.exist?(index_path)
      res.status = 200
      res["Content-Type"] = "text/html; charset=utf-8"
      res.body = File.read(index_path, encoding: "UTF-8")
    else
      res.status = 404
      res.body = "index.html not found"
    end
  else
    res.status = 404
    res.body = "Not found"
  end
end

server.mount_proc "/api/snapshot" do |_req, res|
  snapshot = collect_snapshot
  json_response(res, 200, snapshot)
rescue StandardError => e
  json_response(res, 500, { "error" => e.message })
end

server.mount_proc "/api/watchlist" do |req, res|
  unless req.request_method == "POST"
    next json_response(res, 405, { "error" => "Method not allowed" })
  end

  body = JSON.parse(req.body.to_s)
  action = body["action"].to_s
  title = body["title"].to_s.strip
  items = read_raw_list(WATCHLIST_FILE)

  if action == "add" && !title.empty?
    items << title unless items.any? { |i| i.casecmp(title).zero? }
  elsif action == "remove" && !title.empty?
    items.reject! { |i| i.casecmp(title).zero? }
  end

  write_raw_list(WATCHLIST_FILE, "# Add one movie title per line to watch across Star Cineplex & Jamuna Blockbuster", items)
  json_response(res, 200, { "watchlist" => items })
rescue StandardError => e
  json_response(res, 400, { "error" => e.message })
end

server.mount_proc "/api/social-feeds" do |req, res|
  unless req.request_method == "POST"
    next json_response(res, 405, { "error" => "Method not allowed" })
  end

  body = JSON.parse(req.body.to_s)
  action = body["action"].to_s
  url = body["url"].to_s.strip
  items = read_raw_list(SOCIAL_FEEDS_FILE)

  if action == "add" && url =~ /\Ahttps?:\/\//i
    items << url unless items.include?(url)
  elsif action == "remove" && !url.empty?
    items.delete(url)
  end

  write_raw_list(SOCIAL_FEEDS_FILE, "# Optional: Add public Facebook Page RSS/Atom feed URLs (one per line)", items)
  json_response(res, 200, { "socialFeeds" => items })
rescue StandardError => e
  json_response(res, 400, { "error" => e.message })
end

server.mount_proc "/api/test-telegram" do |req, res|
  unless req.request_method == "POST"
    next json_response(res, 405, { "error" => "Method not allowed" })
  end

  ok = send_telegram("🎬 Movie Tracker Test: Dashboard Telegram alert is working!")
  json_response(res, 200, { "ok" => ok })
end

trap("INT") { server.shutdown }
trap("TERM") { server.shutdown }

puts "Movie Tracker Dashboard running at http://localhost:#{PORT}"
server.start

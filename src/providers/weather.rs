use std::cell::Cell;
use std::sync::mpsc;
use std::time::Duration;

use tokio::sync::broadcast;
use ureq::http::Uri;

use super::_base::Provider;
use crate::data_type::DataType;

const POLL_INTERVAL: Duration = Duration::from_secs(15 * 60);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);

fn weather_url(url: &str) -> Option<Uri> {
    let uri = url.parse::<Uri>().ok()?;
    let authority = uri.authority()?;
    if !matches!(uri.scheme_str(), Some("http" | "https"))
        || authority.host().is_empty()
        || authority.as_str().contains('@')
        || (authority.as_str() != authority.host() && authority.port_u16().is_none())
    {
        return None;
    }
    Some(uri)
}

fn parse_temperature(body: &str) -> Option<i8> {
    let text = body.trim();
    let number = text
        .strip_suffix("°C")
        .or_else(|| text.strip_suffix('C'))
        .unwrap_or(text)
        .trim_end();
    number.replace('−', "-").parse().ok()
}

fn get_weather(url: &Uri, timeout: Duration) -> Result<Option<i8>, ureq::Error> {
    let request = ureq::get(url.clone()).config().timeout_global(Some(timeout)).max_redirects(0);
    // Keep loopback tests independent of the machine's proxy settings.
    #[cfg(test)]
    let request = request.proxy(None);
    let mut response = request.build().call()?;
    if !response.status().is_success() {
        return Err(ureq::Error::StatusCode(response.status().as_u16()));
    }
    let body = response.body_mut().with_config().limit(64).read_to_string()?;
    Ok(parse_temperature(&body))
}

fn send_if_changed(value: i8, last: &mut Option<i8>, sender: &broadcast::Sender<Vec<u8>>) {
    if *last == Some(value) {
        return;
    }
    match sender.send(vec![DataType::Weather as u8, value as u8]) {
        Ok(_) => {
            tracing::info!("Weather Provider sent temperature: {}°C", value);
            *last = Some(value);
        }
        Err(e) => tracing::error!("Weather Provider failed to send data: {}", e),
    }
}

pub struct WeatherProvider {
    host_to_device_sender: broadcast::Sender<Vec<u8>>,
    stop: Cell<Option<mpsc::Sender<()>>>,
    url: Uri,
}

impl WeatherProvider {
    pub fn from_url(host_to_device_sender: broadcast::Sender<Vec<u8>>, url: &str) -> Option<Self> {
        Some(Self {
            host_to_device_sender,
            stop: Cell::new(None),
            url: weather_url(url)?,
        })
    }
}

impl Provider for WeatherProvider {
    fn start(&self) {
        // Each start owns a fresh channel so a quick reconnect cannot revive the previous worker.
        let (stop, stopped) = mpsc::channel();
        self.stop.set(Some(stop));
        let sender = self.host_to_device_sender.clone();
        let url = self.url.clone();
        std::thread::spawn(move || {
            let mut last = None;
            while stopped.try_recv() == Err(mpsc::TryRecvError::Empty) {
                let result = get_weather(&url, REQUEST_TIMEOUT);
                // Discard a response that arrived after a disconnect.
                if stopped.try_recv() != Err(mpsc::TryRecvError::Empty) {
                    break;
                }
                match result {
                    Ok(Some(value)) => send_if_changed(value, &mut last, &sender),
                    Ok(None) => tracing::warn!("Weather Provider received an invalid temperature"),
                    Err(e) => tracing::warn!("Weather Provider request failed: {}", e),
                }
                if stopped.recv_timeout(POLL_INTERVAL) != Err(mpsc::RecvTimeoutError::Timeout) {
                    break;
                }
            }
        });
    }

    fn stop(&self) {
        self.stop.set(None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Write};
    use std::net::TcpListener;

    #[test]
    fn parses_signed_celsius_and_boundaries() {
        for (body, expected) in [
            ("+21°C", 21),
            ("-3°C", -3),
            ("0°C", 0),
            ("−3°C", -3),
            (" \t+12 °C\r\n", 12),
            ("-128°C", i8::MIN),
            ("+127°C", i8::MAX),
            ("−128", i8::MIN),
            ("21C", 21),
            ("42", 42),
        ] {
            assert_eq!(parse_temperature(body), Some(expected), "{body:?}");
        }
    }

    #[test]
    fn rejects_invalid_and_out_of_range_temperatures() {
        for body in [
            "",
            " \n",
            "°C",
            "+",
            "−",
            "++21°C",
            "+-3°C",
            "1+2°C",
            "2°C1",
            "3°C°C",
            "2 1°C",
            "12.5°C",
            "21°F",
            "21°C rain",
            "timeout",
            "<html>3</html>",
            "128°C",
            "-129°C",
            "−129°C",
        ] {
            assert_eq!(parse_temperature(body), None, "{body:?}");
        }
    }

    #[test]
    fn requires_absolute_http_or_https_urls() {
        for url in [
            "https://wttr.in/Hamburg?format=%t",
            "http://localhost:8000",
            "http://[::1]:8080/weather",
        ] {
            assert!(weather_url(url).is_some(), "{url:?}");
        }
        for url in [
            "",
            "wttr.in/Hamburg",
            "//host",
            "ftp://host",
            "file:///tmp/weather",
            "--help",
            "https://",
            "http:///path",
            "https://:80",
            "http://bad host",
            "https://host:invalid",
            "http://host:65536",
            "http://user@host",
            "http://host\n",
        ] {
            assert!(weather_url(url).is_none(), "{url:?}");
        }
    }

    fn serve(listener: TcpListener, status: &str, body: &str) -> std::thread::JoinHandle<()> {
        let response = format!(
            "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        );
        std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let request = BufReader::new(&stream);
            for line in request.lines() {
                if line.unwrap().is_empty() {
                    break;
                }
            }
            stream.write_all(response.as_bytes()).unwrap();
        })
    }

    #[test]
    fn ignores_http_errors_redirects_and_oversized_bodies() {
        let oversized = format!("{:<65}", "21");
        for (status, body) in [("503 Unavailable", "21"), ("302 Found", "21"), ("200 OK", oversized.as_str())] {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            let url = weather_url(&format!("http://{}", listener.local_addr().unwrap())).unwrap();
            let server = serve(listener, status, body);
            assert!(get_weather(&url, REQUEST_TIMEOUT).is_err(), "{status}");
            server.join().unwrap();
        }
    }

    #[test]
    fn times_out_when_server_never_replies() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = weather_url(&format!("http://{}", listener.local_addr().unwrap())).unwrap();
        assert!(matches!(
            get_weather(&url, Duration::from_millis(100)),
            Err(ureq::Error::Timeout(_))
        ));
    }

    #[test]
    fn sends_only_changes_as_signed_weather_bytes() {
        let (sender, mut receiver) = broadcast::channel(4);
        let mut last = None;
        for value in [21, 21, -3, -3, 0] {
            send_if_changed(value, &mut last, &sender);
        }
        for byte in [21, 0xfd, 0] {
            assert_eq!(receiver.try_recv().unwrap(), [0xaf, byte]);
        }
        assert!(receiver.is_empty());
    }

    #[tokio::test]
    async fn resends_first_reading_on_reconnect() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/weather", listener.local_addr().unwrap());
        let (sender, mut receiver) = broadcast::channel(2);
        let provider = WeatherProvider::from_url(sender, &url).unwrap();
        for _ in 0..2 {
            let server = serve(listener.try_clone().unwrap(), "200 OK", "−3°C\n");
            provider.start();
            let data = tokio::time::timeout(Duration::from_secs(3), receiver.recv())
                .await
                .unwrap()
                .unwrap();
            assert_eq!(data, [0xaf, 0xfd]);
            provider.stop();
            server.join().unwrap();
        }
    }
}

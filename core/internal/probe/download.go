package probe

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"time"
)

// Адрес фиксирован. Запрос от панели не должен превращать службу
// в произвольный HTTP-клиент для внутренней сети.
const downloadURL = "https://proof.ovh.net/files/10Mb.dat"
const DownloadSize = 10 << 20
const DownloadTimeout = 30 * time.Second

// Download проверяет ещё не подключённый профиль в отдельном сетевом стеке.
func Download(ctx context.Context, config string) (float64, error) {
	ctx, cancel := context.WithTimeout(ctx, DownloadTimeout)
	defer cancel()
	r, err := run(ctx, config, Options{URL: downloadURL, Timeout: DownloadTimeout, NoRedirect: true, download: true}, nil)
	if err != nil {
		return 0, err
	}
	return r.downloadMbps, nil
}

// DownloadVia использует переданный сокет активного VPN. Без привязки
// делать такой замер нельзя: при обрыве результатом станет скорость WAN.
func DownloadVia(ctx context.Context, dial func(context.Context, string, string) (net.Conn, error)) (float64, error) {
	if dial == nil {
		return 0, errors.New("missing tunnel dialer")
	}
	ctx, cancel := context.WithTimeout(ctx, DownloadTimeout)
	defer cancel()
	tr := &http.Transport{DialContext: dial, DisableKeepAlives: true, DisableCompression: true}
	defer tr.CloseIdleConnections()
	return download(ctx, tr)
}

func download(ctx context.Context, tr http.RoundTripper) (float64, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, downloadURL, nil)
	if err != nil {
		return 0, err
	}
	request.Header.Set("Accept-Encoding", "identity")
	request.Header.Set("User-Agent", "Caelo")
	// RoundTrip не переходит по перенаправлениям. Время включает установление HTTPS.
	start := time.Now()
	res, err := tr.RoundTrip(request)
	if err != nil {
		return 0, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || res.ContentLength != DownloadSize || res.Uncompressed {
		return 0, errors.New("unexpected download response")
	}
	n, err := io.Copy(io.Discard, io.LimitReader(res.Body, DownloadSize+1))
	elapsed := time.Since(start)
	if err != nil || n != DownloadSize || elapsed <= 0 {
		return 0, errors.New("incomplete download")
	}
	if err = ctx.Err(); err != nil {
		return 0, err
	}
	return 8 * float64(n) / 1e6 / elapsed.Seconds(), nil
}

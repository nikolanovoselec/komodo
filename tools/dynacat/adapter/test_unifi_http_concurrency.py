"""Exercise the real network HTTP route and lifecycle warmer together."""
import concurrent.futures
import json
import threading
import urllib.error
import urllib.request

import adapter
import pihole
import unifi


def test_network_bursts_share_warmer_flights_and_fail_closed(monkeypatch):
    clock = [0.0]
    calls = []
    entered = [threading.Event() for _ in range(3)]
    release = [threading.Event() for _ in range(3)]

    def load():
        index = len(calls)
        calls.append(clock[0])
        entered[index].set()
        if not release[index].wait(5):
            raise RuntimeError('fixture timed out')
        if index == 1:
            raise RuntimeError('sensitive-fixture')
        return {'state': 'available', 'devices': [{'generation': index + 1}]}

    source = unifi.UniFiSource(loader=load, clock=lambda: clock[0])
    monkeypatch.setattr(unifi, '_SOURCE', source)
    monkeypatch.setattr(pihole, 'current', lambda: {'state': 'fixture'})
    server = adapter.make_server(('127.0.0.1', 0), lambda: {}, continuous=True,
                                 warmers=[source.refresh], sample_interval=.01)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    url = f'http://127.0.0.1:{server.server_port}/network-current'

    def request(_):
        try:
            response = urllib.request.urlopen(url, timeout=2)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            assert response.headers['Cache-Control'] == 'no-store'
            return response.status, json.load(response)

    def burst():
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            return list(pool.map(request, range(6)))

    def finish_flight():
        worker = source.worker
        assert worker is not None
        worker.join(2)
        assert not worker.is_alive()

    try:
        assert entered[0].wait(2)  # warmer starts before any HTTP request
        for status, data in burst():
            assert status == 503 and data['state'] == 'starting'
            assert data['freshness']['collecting']
        assert calls == [0.0]
        release[0].set()
        finish_flight()
        clock[0] = 4.999
        for status, data in burst():
            assert status == 200 and data['devices'] == [{'generation': 1}]
        assert calls == [0.0]

        clock[0] = 5.0
        assert entered[1].wait(2)  # warmer refreshes without HTTP
        for status, data in burst():
            assert status == 200 and data['devices'] == [{'generation': 1}]
            assert data['freshness']['collecting']
        assert calls == [0.0, 5.0]
        clock[0] = 30.0
        for status, data in burst():
            assert status == 503 and data['state'] == 'stale'
            assert data['devices'] == [] and data['freshness']['collecting']
        release[1].set()
        finish_flight()
        clock[0] = 34.999
        for status, data in burst():
            assert status == 503 and data['state'] == 'error'
            assert data['devices'] == [] and 'sensitive-fixture' not in str(data)
        assert calls == [0.0, 5.0]

        clock[0] = 35.0
        assert entered[2].wait(2)
        for status, data in burst():
            assert status == 503 and data['state'] == 'error'
            assert data['devices'] == [] and data['freshness']['collecting']
        assert calls == [0.0, 5.0, 35.0]
        release[2].set()
        finish_flight()
        for status, data in burst():
            assert status == 200 and data['devices'] == [{'generation': 3}]
    finally:
        for event in release:
            event.set()
        server.shutdown()
        server.server_close()
        thread.join(2)
        if source.worker:
            source.worker.join(2)

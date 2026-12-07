import threading


def test_unifi_refresh_cooldown_and_concurrent_snapshots():
    from unifi import UniFiSource

    clock = [0.0]
    entered, release = threading.Event(), threading.Event()
    calls = []

    def loader():
        calls.append(clock[0])
        entered.set()
        assert release.wait(2)
        return {'state': 'available', 'devices': ['fixture']}

    source = UniFiSource(loader=loader, clock=lambda: clock[0])
    source.refresh()
    try:
        assert entered.wait(1)
        results = []
        def request():
            source.refresh()
            results.append(source.snapshot()['state'])
        threads = [threading.Thread(target=request) for _ in range(20)]
        for thread in threads: thread.start()
        for thread in threads: thread.join(1)
        assert all(not thread.is_alive() for thread in threads)
        assert calls == [0.0]
        assert results == ['starting'] * 20
    finally:
        release.set()
        source.worker.join(2)
    clock[0] = 4.999
    for _ in range(20): source.refresh()
    assert calls == [0.0]
    clock[0] = 5.0
    source.refresh()
    source.worker.join(2)
    assert calls == [0.0, 5.0]


def test_unifi_stale_and_failed_refresh_hide_previous_sample():
    from unifi import UniFiSource

    clock = [0.0]
    calls = []
    def loader():
        calls.append(1)
        if len(calls) > 1:
            raise RuntimeError('sensitive-fixture')
        return {'state': 'available', 'devices': ['fixture']}

    source = UniFiSource(loader=loader, clock=lambda: clock[0])
    source.refresh()
    source.worker.join(2)
    assert source.snapshot()['devices'] == ['fixture']
    clock[0] = 30
    assert source.snapshot()['state'] == 'stale'
    assert source.snapshot()['devices'] == []
    source.refresh()
    source.worker.join(2)
    result = source.snapshot()
    assert result['state'] == 'error'
    assert result['devices'] == []
    assert 'sensitive-fixture' not in str(result)
    clock[0] = 34.999
    source.refresh()
    assert len(calls) == 2


def test_unifi_warmer_refreshes_without_rendering_snapshot(monkeypatch):
    import adapter
    import unifi

    calls = []
    monkeypatch.setenv('DYNACAT_UNIFI_TOKEN', 'fixture')
    monkeypatch.delenv('PIHOLE_API_KEY', raising=False)
    monkeypatch.setattr(unifi._SOURCE, 'refresh', lambda: calls.append('refresh'))
    monkeypatch.setattr(unifi._SOURCE, 'snapshot', lambda: calls.append('snapshot'))

    class Server:
        def __enter__(self): return self
        def __exit__(self, *args): pass
        def serve_forever(self): pass

    def server(address, loader, **kwargs):
        kwargs['warmers'][-1]()
        return Server()

    monkeypatch.setattr(adapter, 'make_server', server)
    adapter.main()
    assert calls == ['refresh']

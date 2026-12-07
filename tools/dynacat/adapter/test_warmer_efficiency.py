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

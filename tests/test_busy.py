"""同機多個 session 同時同步：晚到的等先到的做完並沿用其結果。"""
import threading
import time

import pytest

from cc_sync import core


@pytest.fixture(autouse=True)
def fast_wait(monkeypatch):
    monkeypatch.setattr(core, "BUSY_POLL_SECONDS", 0.02)
    monkeypatch.setattr(core, "BUSY_WAIT_SECONDS", 5)


def hold_lock(m, seconds: float, then=None) -> threading.Thread:
    """模擬另一個 session 持鎖 seconds 秒；釋放前執行 then（例如寫下它的結果）。"""
    m.paths.state_dir.mkdir(parents=True, exist_ok=True)
    m.paths.lock.write_text("other")

    def run():
        time.sleep(seconds)
        if then:
            then()
        m.paths.lock.unlink()
    t = threading.Thread(target=run)
    t.start()
    return t


def test_waits_for_the_running_sync_and_reuses_its_result(machine, remote):
    w1 = machine("w1", {"language": "繁體中文"})
    assert w1.bootstrap(remote).ok
    other = core.Result("sync", committed=True, needs_restart=True)
    t = hold_lock(w1, 0.2, then=lambda: core._record(w1.paths, other))
    r = w1.sync()
    t.join()
    assert r.ok and r.shared_run and r.needs_restart and r.committed


def test_runs_itself_when_the_holder_was_not_a_sync(machine, remote):
    w1 = machine("w1", {"language": "繁體中文"})
    assert w1.bootstrap(remote).ok
    t = hold_lock(w1, 0.2)  # 例如 /sync remote：沒有留下新的 sync 結果
    r = w1.sync()
    t.join()
    assert r.ok and not r.shared_run and r.error is None


def test_stale_result_is_not_reused(machine, remote):
    w1 = machine("w1", {"language": "繁體中文"})
    assert w1.bootstrap(remote).ok
    assert w1.sync().ok  # 留下一筆比本次開始還早的結果
    t = hold_lock(w1, 0.2)
    r = w1.sync()
    t.join()
    assert r.ok and not r.shared_run


def test_still_busy_after_the_wait_reports_busy(machine, remote, monkeypatch):
    monkeypatch.setattr(core, "BUSY_WAIT_SECONDS", 0.1)
    w1 = machine("w1", {"language": "繁體中文"})
    assert w1.bootstrap(remote).ok
    t = hold_lock(w1, 0.5)
    r = w1.sync()
    t.join()
    assert not r.ok and r.error == core.BUSY

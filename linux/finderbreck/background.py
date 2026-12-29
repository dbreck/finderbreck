"""Runs slow work off the main thread and brings the answer back to it."""
from concurrent.futures import ThreadPoolExecutor
from gi.repository import GLib

pool = ThreadPoolExecutor(8, "fb")
slow = ThreadPoolExecutor(3, "fb-thumbs")


def work(function, done=None, executor=None):
    """done(result, error) on the main thread."""
    def run():
        result = error = None
        try:
            result = function()
        except Exception as problem:
            error = problem
        if done:
            GLib.idle_add(lambda: done(result, error) and False)
    return (executor or pool).submit(run)

#!/usr/bin/env python3
"""Scenario driver for the mask_compare node specs (a fake scheduler and
data source).

Usage: mc_tools.py <scenario.json>

Plays one scenario against a running mask_compare node and prints, on
stdout, one JSON document with what it saw:

  {"ready": true|false,                   # endpoints matched before playing
   "results": [{"request_id", "stamp": [sec, nanosec], "frame_id",
                "pairs": [[instance_id_a, instance_id_b], ...],
                "comparisons": [{<every MaskComparison field>}]}, ...],
   "statuses": [{"request_id", "step", "state", "detail"}, ...]}

state is STARTED / DONE / FAILED / TIMEOUT / SKIPPED. Scenario (JSON):

  {"sched": "/pipeline_scheduler",          # scheduler.node of the node
   "target": "/t/mask_compare/input/target",
   "reference": "/t/mask_compare/input/reference",
   "result": "/t/mask_compare/output/result",
   "linger": 2.0,                            # seconds to keep listening at the end
   "steps": [
     {"command": {"mode": "ONCE"|"CONTINUOUS"|"STOP", "request_id": "r1",
                  "step": "mask_compare", "timeout_ms": 5000}},
     {"send": {"port": "target"|"reference", "request_id": "r1",
               "prompt": "A", "stamp": [sec, nanosec], "frame_id": "cam",
               "instances": [{"id": 1, "confidence": 0.9,
                              "width": 4, "height": 4,
                              "fg": [[x, y], ...],
                              "encoding": "mono8",      # optional
                              "step": 4, "data_len": 16  # optional overrides
                             }, ...]}},
     {"sleep": 0.5},
     {"wait_results": {"count": 1, "within": 10}},
     {"wait_status": {"request_id": "r1", "state": "DONE", "within": 10}}
   ]}

The driver waits (up to 30 s) until the node subscribes to the two inputs
and the scheduler's step_command and publishes the result before playing.
Exit status 0 unless the scenario file is unusable.
"""
import json
import sys
import time

import rclpy
from rclpy.node import Node
from rclpy.qos import (DurabilityPolicy, HistoryPolicy, QoSProfile,
                       ReliabilityPolicy)
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus, Wiring, WiringEntry
from vision_interfaces.msg import (Instance, MaskComparisonArray,
                                   SegmentationResult)

DATA_QOS = QoSProfile(reliability=ReliabilityPolicy.RELIABLE,
                      durability=DurabilityPolicy.VOLATILE,
                      history=HistoryPolicy.KEEP_LAST, depth=10)
CMD_QOS = DATA_QOS
STATUS_QOS = QoSProfile(reliability=ReliabilityPolicy.RELIABLE,
                        durability=DurabilityPolicy.VOLATILE,
                        history=HistoryPolicy.KEEP_LAST, depth=100)
WIRING_QOS = QoSProfile(reliability=ReliabilityPolicy.RELIABLE,
                        durability=DurabilityPolicy.TRANSIENT_LOCAL,
                        history=HistoryPolicy.KEEP_LAST, depth=1)
MODES = {'ONCE': StepCommand.ONCE, 'CONTINUOUS': StepCommand.CONTINUOUS,
         'STOP': StepCommand.STOP}
STATES = {StepStatus.STARTED: 'STARTED', StepStatus.DONE: 'DONE',
          StepStatus.FAILED: 'FAILED', StepStatus.TIMEOUT: 'TIMEOUT',
          StepStatus.SKIPPED: 'SKIPPED'}
FIELDS = ('prompt_name_a', 'instance_id_a', 'prompt_name_b', 'instance_id_b',
          'centroid_dx', 'centroid_dy', 'centroid_distance',
          'boundary_hausdorff', 'boundary_gap', 'non_overlap_pixels',
          'overlap_pixels', 'a_pixels', 'b_pixels')


def jsonable(v):
    # NaN is not JSON: the specs read it as the string "nan".
    if isinstance(v, float) and v != v:
        return 'nan'
    return v


class Driver(Node):
    def __init__(self, sc):
        super().__init__('mc_driver')
        self.sc = sc
        sched = sc.get('sched', '/pipeline_scheduler')
        self.cmd_topic = f'{sched}/step_command'
        self.cmd_pub = self.create_publisher(StepCommand, self.cmd_topic, CMD_QOS)
        self.wiring_pub = self.create_publisher(Wiring, f'{sched}/wiring', WIRING_QOS)
        self.extra_pubs = {}
        self.data_pubs = {
            'target': self.create_publisher(SegmentationResult, sc['target'], DATA_QOS),
            'reference': self.create_publisher(SegmentationResult, sc['reference'], DATA_QOS),
        }
        self.results = []
        self.statuses = []
        self.create_subscription(MaskComparisonArray, sc['result'],
                                 self.on_result, DATA_QOS)
        self.create_subscription(StepStatus, f'{sched}/step_status',
                                 self.on_status, STATUS_QOS)

    def on_result(self, m):
        self.results.append({
            'request_id': m.header.request_id,
            'stamp': [m.header.stamp.sec, m.header.stamp.nanosec],
            'frame_id': m.header.frame_id,
            'pairs': [[c.instance_id_a, c.instance_id_b] for c in m.comparisons],
            'comparisons': [
                dict({f: jsonable(getattr(c, f)) for f in FIELDS},
                     centroid_a=[jsonable(c.centroid_a.x), jsonable(c.centroid_a.y), c.centroid_a.z],
                     centroid_b=[jsonable(c.centroid_b.x), jsonable(c.centroid_b.y), c.centroid_b.z])
                for c in m.comparisons],
        })

    def on_status(self, s):
        self.statuses.append({'request_id': s.request_id, 'step': s.step,
                              'state': STATES.get(s.state, str(s.state)),
                              'detail': s.detail})

    def spin_for(self, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            rclpy.spin_once(self, timeout_sec=0.05)

    def wait(self, cond, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if cond():
                return True
            rclpy.spin_once(self, timeout_sec=0.05)
        return cond()

    def matched(self):
        return (self.count_subscribers(self.sc['target']) > 0
                and self.count_subscribers(self.sc['reference']) > 0
                and self.count_subscribers(self.cmd_topic) > 0
                and self.count_publishers(self.sc['result']) > 0)

    def command(self, c):
        self.cmd_pub.publish(StepCommand(
            request_id=c.get('request_id', ''), step=c.get('step', 'mask_compare'),
            mode=MODES[c['mode']], timeout_ms=int(c.get('timeout_ms', 5000))))

    def wiring(self, entries):
        self.wiring_pub.publish(Wiring(entries=[
            WiringEntry(step=e['step'], port=e['port'], topic=e['topic']) for e in entries]))

    def send(self, s):
        msg = SegmentationResult()
        msg.header.request_id = s['request_id']
        sec, nanosec = s.get('stamp', [0, 0])
        msg.header.stamp.sec = int(sec)
        msg.header.stamp.nanosec = int(nanosec)
        msg.header.frame_id = s.get('frame_id', 'cam')
        msg.prompt_name = s.get('prompt', 'A' if s['port'] == 'target' else 'B')
        for spec in s.get('instances', []):
            msg.instances.append(instance(spec))
        if 'topic' in s:
            pub = self.extra_pubs.get(s['topic'])
            if pub is None:
                pub = self.create_publisher(SegmentationResult, s['topic'], DATA_QOS)
                self.extra_pubs[s['topic']] = pub
                self.wait(lambda: pub.get_subscription_count() > 0, 5)
            pub.publish(msg)
        else:
            self.data_pubs[s['port']].publish(msg)


def instance(spec):
    w, h = int(spec['width']), int(spec['height'])
    step = int(spec.get('step', w))
    data = bytearray(step * h)
    for x, y in spec.get('fg', []):
        data[y * step + x] = 255
    if 'data_len' in spec:
        data = data[:int(spec['data_len'])].ljust(int(spec['data_len']), b'\0')
    i = Instance()
    i.instance_id = int(spec['id'])
    i.confidence = float(spec.get('confidence', 0.5))
    i.mask.encoding = spec.get('encoding', 'mono8')
    i.mask.width = w
    i.mask.height = h
    i.mask.step = step
    i.mask.data = bytes(data)
    return i


def main():
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    with open(sys.argv[1], encoding='utf-8') as f:
        sc = json.load(f)
    rclpy.init()
    d = Driver(sc)
    if 'wiring' in sc:
        d.wiring(sc['wiring'])
    ready = d.wait(d.matched, 30)
    if ready:
        d.spin_for(0.5)  # let discovery settle in both directions
        for step in sc.get('steps', []):
            if 'wiring' in step:
                d.wiring(step['wiring'])
                d.spin_for(1.0)
            elif 'command' in step:
                d.command(step['command'])
                d.spin_for(0.3)
            elif 'send' in step:
                d.send(step['send'])
                d.spin_for(0.05)
            elif 'sleep' in step:
                d.spin_for(float(step['sleep']))
            elif 'wait_results' in step:
                w = step['wait_results']
                d.wait(lambda: len(d.results) >= int(w['count']), float(w.get('within', 10)))
            elif 'wait_status' in step:
                w = step['wait_status']
                d.wait(lambda: any(s['request_id'] == w['request_id'] and s['state'] == w['state']
                                   for s in d.statuses), float(w.get('within', 10)))
            else:
                print(f'mc_tools: unknown step {step}', file=sys.stderr)
                return 2
        d.spin_for(float(sc.get('linger', 2.0)))
    print(json.dumps({'ready': ready, 'results': d.results, 'statuses': d.statuses}))
    d.destroy_node()
    rclpy.shutdown()
    return 0


if __name__ == '__main__':
    sys.exit(main())

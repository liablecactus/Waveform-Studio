extends Control

var active := false
var time := 0.0
var accent := Color("#bcff73")

func _process(delta: float) -> void:
	if active:
		time += delta
		queue_redraw()

func _draw() -> void:
	var count := maxi(10, int(size.x / 7))
	var separation := size.x / count
	for i in count:
		var x := (i + 0.5) * separation
		var phase := float(i) / count
		var shape := absf(sin(i * 1.73 + time * 8)) * (0.4 + 0.6 * sin(phase * PI))
		var height := (0.16 + shape * (0.79 if active else 0.55)) * size.y
		draw_line(Vector2(x, (size.y - height) / 2), Vector2(x, (size.y + height) / 2), accent.lerp(Color("#49574d"), 0.60 if not active else 0.18 + phase * 0.35), 2.0, true)

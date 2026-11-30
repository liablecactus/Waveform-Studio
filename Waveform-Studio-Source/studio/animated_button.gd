extends Button

var motion: Tween

func _ready() -> void:
	mouse_entered.connect(_animate.bind(1.025))
	mouse_exited.connect(_animate.bind(1.0))
	button_down.connect(_animate.bind(0.96))
	button_up.connect(_animate.bind(1.0))

func _animate(scale_value: float) -> void:
	pivot_offset = size / 2.0
	if motion and motion.is_valid():
		motion.kill()
	motion = create_tween()
	motion.tween_property(self, "scale", Vector2.ONE * scale_value, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

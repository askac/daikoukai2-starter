extends Control

signal closed

const Contact := preload("res://src/tavern_contact.gd")
const Action := Contact.Action
const Question := Contact.Question
const Dialogue := preload("res://src/facility_dialogue.gd")
enum Page { PRICE, TALK, SHARE, GIFT, CONFIRM, ASK, NATION, CATEGORY, REPORT }
var contact: Contact
var page: Page
var selected_gift: int
var nation: int
var from_job: bool
var report_pages: Array[String]
var last_action := Action.SHARE


func _ready() -> void:
	%Choices.item_activated.connect(func(_index): _apply())
	%Apply.pressed.connect(_apply)
	%Back.pressed.connect(back)


func begin(person: Contact, dialogue) -> void:
	contact = person
	if contact.id < 0:
		return
	var index: int = dialogue.ids.find(Contact.PORTRAIT_BASE + contact.id)
	%Portrait.texture = null
	if index >= 0 and dialogue.portraits:
		var face := AtlasTexture.new()
		face.atlas = dialogue.portraits
		face.region = Rect2(Vector2(index * Dialogue.FACE.x, 0), Dialogue.FACE)
		%Portrait.texture = face
	var title := Contact.Records.display_name([5, contact.id, 0], contact.story)
	%Name.text = title
	last_action = Action.INVESTIGATE if contact.restricted else Action.SHARE
	show()
	_show(Page.PRICE, contact.message(146) % title)
	if contact.story.gold < Contact.FEE:
		%Speech.text += "\n" + contact.message(147)
		%Apply.disabled = true
		%Back.grab_focus()


func _show(next: Page, text: String, labels: Array = [], first := 0) -> void:
	page = next
	%Gold.text = get_meta("balance") % contact.story.gold
	%Speech.text = text
	%Choices.clear()
	for i in range(first, labels.size()):
		%Choices.add_choice(labels[i], i)
	%Choices.visible = %Choices.item_count > 0
	%Apply.disabled = false
	%Apply.text = get_meta("continue" if page == Page.REPORT else "confirm")
	if %Choices.visible:
		%Choices.grab_focus()
	else:
		%Apply.grab_focus()


func _talk(text := "") -> void:
	_show(Page.TALK, text, contact.opening.contact_labels, Action.INVESTIGATE if contact.restricted else Action.SHARE)
	%Choices.select(%Choices.get_item_index(last_action))


func _questions(text: String) -> void:
	_show(Page.ASK, text, contact.opening.question_labels)
	if not contact.has_job():
		%Choices.set_item_disabled(Question.JOB, true)
		%Choices.select(Question.LIKES)


func _list_gifts() -> void:
	var gifts := contact.gifts()
	if gifts.is_empty():
		_talk(contact.message(330 if contact.flags & 1 else 331))
		return
	_show(Page.GIFT, contact.opening.contact_labels[Action.GIFT])
	for item in gifts:
		%Choices.add_choice(Contact.Records.display_name([17, item, 0], contact.story), item)
	%Choices.show()
	%Choices.grab_focus()


func _investigate(job: bool) -> void:
	from_job = job
	if not job:
		if contact.days() > 0:
			_talk(contact.message(537))
			return
		if contact.days() == 0:
			report_pages = contact.report()
			_show(Page.REPORT, report_pages.pop_front())
			return
		if not contact.willing():
			_talk(contact.message(533))
			return
	_show(Page.NATION, contact.message(534), Contact.Records.guild_info.countries)


func _act(action: int) -> void:
	last_action = action
	match action:
		Action.SHARE:
			var sites := contact.discoveries()
			if sites.is_empty():
				_talk(contact.message(312))
				return
			_show(Page.SHARE, contact.opening.contact_labels[action])
			for site in sites:
				%Choices.add_choice(Contact.Records.display_name([18, site, 0], contact.story), site)
			%Choices.show()
			%Choices.grab_focus()
		Action.GIFT: _list_gifts()
		Action.INVESTIGATE: _investigate(false)
		Action.ASK: _questions(contact.message(398))


func _apply() -> void:
	if not is_visible_in_tree() or %Apply.disabled:
		return
	var chosen: int = %Choices.get_selected_id()
	if %Choices.visible and (chosen < 0 or %Choices.is_item_disabled(%Choices.selected)):
		return
	match page:
		Page.PRICE:
			if contact.enter():
				_talk()
		Page.TALK: _act(chosen)
		Page.SHARE: _talk(contact.share(chosen))
		Page.GIFT:
			selected_gift = chosen
			_show(Page.CONFIRM, get_meta("give") % Contact.Records.display_name([17, chosen, 0], contact.story))
		Page.CONFIRM: _talk(contact.give(selected_gift))
		Page.ASK:
			match chosen:
				Question.JOB:
					if contact.investigation_job():
						_investigate(true)
					else:
						_questions(contact.job_hint())
				Question.LIKES: _questions(contact.likes())
				Question.AGE: _questions(contact.age())
		Page.NATION:
			nation = chosen
			_show(Page.CATEGORY, contact.message(535), contact.categories(nation))
		Page.CATEGORY:
			if contact.commission(nation, chosen, from_job):
				var answer := contact.message(536) % contact.days()
				if from_job:
					_questions(answer)
				else:
					_talk(answer)
		Page.REPORT:
			if report_pages.is_empty():
				contact.finish_report()
				_talk()
			else:
				_show(Page.REPORT, report_pages.pop_front())


func back() -> void:
	match page:
		Page.PRICE, Page.TALK:
			hide()
			closed.emit()
		Page.CONFIRM: _list_gifts()
		Page.CATEGORY: _investigate(from_job)
		Page.NATION:
			if from_job:
				_questions(contact.message(398))
			else:
				_talk()
		_: _talk()

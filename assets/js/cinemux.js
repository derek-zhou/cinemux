// the map that hold all the fragments of the html
var dom_fragments = new Map();
var dom_fragment_alias = new Map();
var scroll_positions = new Map();
var repaint_dirty = false;
var user_input_dirty_count = 0;
var should_extract_template = true;

// the client to server access stack
var c2s_promise_top = null;

// for polling
var polling_source = null;

function add_content(content) {
    // content is a bunch of templates
    for (const current of content.children) {
	if (current instanceof HTMLTemplateElement) {
	    let id = current.getAttribute("id");
	    dom_fragments.set(id, current.content.cloneNode(true));
	} else {
	    console.error("Unrecognized patch item: " + current);
	}
    }
    repaint_dirty = true;
}

function initial_paint() {
    let frag = extract_template(document.body);
    dom_fragments.set("_", frag);
    let title_frag = extract_template(document.title);
    dom_fragments.set("_title", title_frag);
    // extract is one time only
    should_extract_template = false;
    let link = document.head.querySelector('link[rel="theater"]');
    if (link) {
	polling_source = {
	    href: link.getAttribute("href"),
	    version: "0.0",
	    in_progress: false
	};
	poll(polling_source);
    }
}

function extract_template(elem) {
    let container = elem.shadowRoot || elem;
    return clone_content(container);
}

function clone_content(container) {
    let frag = new DocumentFragment();
    if (typeof container === "string") {
	// title is a string, not a node
	frag.append(container);
    } else {
	for (const node of container.childNodes) {
	    let clone = clone_node(node);
	    if (clone) {
		frag.append(clone);
	    }
	}
    }
    return frag;
}

// this is a deep clone except the custom divs. Have to walk the tree and not rely
// on cloneNode(true)
function clone_node(node) {
    let clone = node.cloneNode();
    if (node instanceof HTMLElement) {
	// we cannot rely on custom element's class name here. may not be connected
	switch(node.tagName) {
	case "BACKUP-DIV":
	    // backup div should not be included in the clone
	    return null;
	case "SPLICE-DIV":
	    // splice div should be shallow
	    return clone;
	case "SHADOW-DIV":
	    // shadow div should be shallow
	    return clone;
	default:
	    // everything else should be a deep copy
	    let frag = clone_content(node);
	    clone.append(frag);
	}
    }
    return clone;
}

function find_action_container(elem) {
    let next = elem.nextElementSibling;
    if (!next)
	return null;
    else if (next.tagName == "CUSTOM-INPUT")
	return next;
    else
	return find_action_container(next);
}

function find_target_element(elem) {
    let prev = elem.previousElementSibling;
    if (!prev)
	return null;
    else if (prev.tagName.indexOf("-") == -1)
	return prev;
    else
	return find_target_element(prev);
}

function meta_get(head, name) {
    let meta = head.querySelector('meta[name="' + name + '"]');
    if (meta)
	return meta.content;
    else
	return null;
}

function force_repaint() {
    let title = dom_fragments.get("_title").textContent;
    let fragment = dom_fragments.get("_");
    const new_body = document.createElement("body");
    new_body.appendChild(fragment.cloneNode(true));
    document.body = new_body;
    if (title)
	document.title = title;
    repaint_dirty = false;
}

function repaint() {
    if (repaint_dirty && user_input_dirty_count == 0)
	force_repaint();
}

function perform_actions(e) {
    e.preventDefault();
    const target = e.currentTarget;
    let action_container = target;
    let stash = new Map();
    let repaint_needed = false;

    // prestash input values
    switch(target.tagName) {
    case "INPUT":
	action_container = find_action_container(target);
	stash.set("name", target.getAttribute("name"));
	stash.set("value", target.getAttribute("value"));
    case "TEXTAREA":
	action_container = find_action_container(target);
	stash.set("name", target.getAttribute("name"));
	stash.set("value", target.value);
	break;
    default:
	repaint_needed = true;
    }

    for (const current of action_container.children) {
	if (current instanceof CustomAction) {
	    stash = current.perform(stash);
	}
    }
    if (repaint_needed) {
	user_input_dirty_count = 0;
	repaint();
    }
}

function highlight(elem) {
    elem.classList.add("highlighted-fragment");
}

function maybe_highlight_child(root) {
    if (location.hash) {
	let elem = root.querySelector(location.hash);
	if (elem)
	    highlight(elem);
	return elem;
    }
}

function maybe_highlight(elem, id) {
    if (location.hash && id == location.hash.substring(1)) {
	highlight(elem);
	return elem;
    }
}

class BackupDiv extends HTMLElement {
    constructor() {
	super();
    }

    connectedCallback() {
	let id = this.getAttribute("id");
	if (should_extract_template) {
	    let frag = extract_template(this);
	    dom_fragments.set(id, frag);
	}
    }
}

class SpliceDiv extends HTMLElement {
    constructor() {
	super();
    }

    connectedCallback() {
	this.addEventListener("scroll", this);
	let target = this.getAttribute("target");
	let id = this.getAttribute("id");
	if (should_extract_template) {
	    let frag = extract_template(this);
	    if (id) {
		dom_fragments.set(id, frag);
		dom_fragment_alias.set(target, id);
	    } else {
		dom_fragments.set(target, frag);
	    }
	} else {
	    let fragment;
	    if (dom_fragment_alias.has(target)) {
		fragment = dom_fragments.get(dom_fragment_alias.get(target));
	    } else {
		fragment = dom_fragments.get(target);
	    }
	    if (fragment) {
		this.appendChild(fragment.cloneNode(true));
		if (scroll_positions.has(target))
		    this.scrollTop = scroll_positions.get(target);
	    }
	}
	maybe_highlight(this, target) || maybe_highlight_child(this);
    }

    handleEvent(e) {
	let target = this.getAttribute("target");

	switch (e.type) {
	case "scroll":
	    // save the scroll top for future use
	    let top = this.scrollTop;
	    if (top != 0)
		scroll_positions.set(target, top);
	    break;
	}
    }
}

class ShadowDiv extends HTMLElement {
    constructor() {
	super();
    }

    connectedCallback() {
	this.addEventListener("scroll", this);
	let target = this.getAttribute("target");
	let id = this.getAttribute("id");
	let shadowRoot = this.shadowRoot;
	if (should_extract_template) {
	    let frag = extract_template(this);
	    if (id) {
		dom_fragments.set(id, frag);
		dom_fragment_alias.set(target, id);
	    } else {
		dom_fragments.set(target, frag);
	    }
	} else {
	    let fragment;
	    if (dom_fragment_alias.has(target)) {
		fragment = dom_fragments.get(dom_fragment_alias.get(target));
	    } else {
		fragment = dom_fragments.get(target);
	    }
	    if (fragment) {
		shadowRoot = this.attachShadow({ mode: "open" });
		let style_str = this.getAttribute("shadow-styles");
		if (style_str) {
		    let styles = style_str.split(" ");
		   // hide host initially to avoid FOUC
		    const s = document.createElement("style");
		    s.append(":host {visibility: hidden;}");
		    shadowRoot.append(s);
		    for (const one of styles) {
			const link = document.createElement("link");
			link.setAttribute("rel", "stylesheet");
			link.setAttribute("href", one);
			shadowRoot.append(link);
		    }
		}
		shadowRoot.appendChild(fragment.cloneNode(true));
	    }
	}
	maybe_highlight(this, target) || maybe_highlight_child(shadowRoot);
    }

    handleEvent(e) {
	let target = this.getAttribute("target");

	switch (e.type) {
	case "scroll":
	    // save the scroll top for future use
	    let top = this.scrollTop;
	    if (top != 0)
		scroll_positions.set(target, top);
	    break;
	}
    }
}

class LocalDate extends HTMLElement {
    constructor() {
	super();
    }

    connectedCallback() {
	let date = new Date(this.textContent);
	if (date)
	    this.textContent = date.toLocaleString();
    }
}

class CustomInput extends HTMLElement {
    initial_value = "";

    constructor() {
	super();
    }

    connectedCallback() {
	let target = find_target_element(this);
	this.initial_value = target.getAttribute("value");
	// autofocus is not working in repaint without this help
	if (target.hasAttribute("autofocus"))
	    target.focus();
	target.addEventListener("focus", this);
	target.addEventListener("blur", this);
    }

    handleEvent(e) {
	let elem = e.currentTarget;

	switch (e.type) {
	case "focus":
	    if (elem.value == this.initial_value) {
		user_input_dirty_count ++;
	    }
	    break;
	case "blur":
	    // we reset counter at user action, so need to protect race cond that cause negative
	    if (elem.value == this.initial_value && user_input_dirty_count > 0) {
		user_input_dirty_count --;
	    }
	    break;
	}
    }
}

class CustomFile extends HTMLElement {
    maxWidth = 768;
    maxHeight = 1024;

    constructor() {
	super();
    }

    connectedCallback() {
	let target = find_target_element(this);
	target.addEventListener("change", this);
    }

    async handleEvent(e) {
	let target = e.currentTarget;
	let href = this.getAttribute("href") || location;

	switch (e.type) {
	case "change":
	    let file = target.files[0];
	    if (this.hasAttribute("resize")) {
		let blob = await this.resize_image(file);
		upload(href, blob, target);
	    } else {
		upload(href, file, target);
 	    }
	    break;
	}
    }

    scale_ratio(w, h) {
	let wr = Math.ceil(w/this.maxWidth);
	let hr = Math.ceil(h/this.maxHeight);
	if (wr > hr)
	    return wr;
	else
	    return hr;
    }

    scale_canvas(canvas, scale) {
	const scaledCanvas = document.createElement('canvas');
	scaledCanvas.width = canvas.width / scale;
	scaledCanvas.height = canvas.height / scale;

	scaledCanvas
	    .getContext('2d')
	    .drawImage(canvas, 0, 0, scaledCanvas.width, scaledCanvas.height);

	return scaledCanvas;
    }

    async resize_image(file) {
	let canvas = document.createElement('canvas');
	const img = document.createElement('img');

	img.src = await new Promise((resolve) => {
	    const reader = new FileReader();
	    reader.onload = (e) => resolve(e.target.result);
	    reader.readAsDataURL(file);
	});
	await new Promise((resolve) => {
	    img.onload = resolve;
	});

	// draw image in canvas element
	canvas.width = img.width;
	canvas.height = img.height;
	canvas.getContext('2d').drawImage(img, 0, 0, canvas.width, canvas.height);

	if (img.width > this.maxWidth || img.height > this.maxHeight) {
	    let ratio = this.scale_ratio(img.width, img.height);
	    canvas = this.scale_canvas(canvas, ratio);
	}

	let blob = await new Promise((resolve) => {
	    canvas.toBlob(resolve, 'image/jpeg');
	});
	return blob;
    }
}

class CustomAction extends HTMLElement {
    constructor() {
	super();
    }

    connectedCallback() {
	let parent = this.parentElement;
	let target;

	switch(parent.tagName) {
	case "FORM":
	    parent.addEventListener("submit", perform_actions);
	    break;
	case "CUSTOM-INPUT":
	    target = find_target_element(parent);
	    target.addEventListener("blur", perform_actions);
	    break;
	default:
	    parent.addEventListener("click", perform_actions);
	}
    }

    perform(stash) {
	let type = this.getAttribute("type");
	let key = this.getAttribute("key");
	let value = this.getAttribute("value");
	let href = this.getAttribute("href");
	let src = this.getAttribute("src");
	let target = this.getAttribute("target");
	let form, data;

	switch (type) {
	case "jump":
	    href = "#" + target;
	    // assigning to location has side effect, so to minimize unnecessary churn
	    if (location.hash != href) {
		location.hash = href;
		repaint_dirty = true;
	    }
	    break;
	case "stash":
	    // stash value to a key for later post
	    stash.set(key, value);
	    break;
	case "get":
	    // get from href.
	    get(href, this.parentElement);
	    break;
	case "post":
	    // post from the form data from enclosing form to href
	    // if href is missing, use the form action if there is a form, or the curent location
	    form = this.closest("form");
	    if (form) {
		href = href || form.getAttribute("action");
		data = new FormData(form);
	    } else {
		data = new FormData();
	    }
	    href = href || location;
	    stash.forEach((v, k) => {
		if (v)
		    data.set(k, v);
		else
		    data.set(k, "");
	    });
	    post(href, data, this.parentElement);
	    break;
	case "reuse":
	    dom_fragment_alias.set(target, src);
	    repaint_dirty = true;
	    break;
	case "clear":
	    dom_fragments.delete(target);
	    repaint_dirty = true;
	    break;
	default:
	    console.error("Unrecognized action type: " + type);
	}
	return stash;
    }
}

customElements.define("local-date", LocalDate);
customElements.define("custom-action", CustomAction);
customElements.define("custom-input", CustomInput);
customElements.define("custom-file", CustomFile);
customElements.define("backup-div", BackupDiv);
customElements.define("shadow-div", ShadowDiv);
customElements.define("splice-div", SpliceDiv);

async function cb_request(prev, request, elem) {
    await prev;
    elem.setAttribute("disabled", "");
    const progressBar = document.createElement("div");
    progressBar.classList.add("progress-bar");
    document.body.append(progressBar);
    let response = await fetch(request);
    if (response.status == 200) {
	let text = await response.text();
	let template = document.createElement("template");
	template.innerHTML = text;
	add_content(template.content);
	// will destroy body, se we don't care about progress bar and disable element
	repaint();
	return;
    } else if (response.status == 204) {
	// no content could contain redirect
	let loc = response.headers.get("x-redirect-location");
	if (loc)
	    location = loc;
    } else {
	// either theater backend is gone or there is some network issue, reload to reboot
	location.reload();
    }
    progressBar.remove();
    elem.removeAttribute("disabled", "");
}

function get_request(href) {
    return new Request(href, {
	mode: "same-origin",
	cache: "no-store",
	headers: {"x-requested-with": "XMLHttpRequest"},
	credentials: "same-origin"
    });
}

function post_request(href, data) {
    return new Request(href, {
	method: "POST",
	body: data,
	mode: "same-origin",
	cache: "no-store",
	headers: {"x-requested-with": "XMLHttpRequest"},
	credentials: "same-origin"
    });
}

function upload_request(href, file) {
    let mime, filename;
    if (file instanceof File) {
	mime = "application/octet-stream";
	filename = file.name;
    } else if (file.type == "image/jpeg") {
	mime = "image/jpeg";
	filename = "default.jpg";
    } else {
	mime = "application/octet-stream";
	filename = "default.bin";
    }
    return new Request(href, {
	method: "POST",
	body: file,
	mode: "same-origin",
	cache: "no-store",
	headers: {
	    "x-requested-with": "XMLHttpRequest",
	    "Content-Type": mime,
	    "x-upload-file-name": stringToBase64(filename)
	},
	credentials: "same-origin"
    });
}

function stringToBase64(string) {
    const bytes = new TextEncoder().encode(string);
    const binString = Array.from(bytes, (byte) =>
	String.fromCodePoint(byte),
    ).join("");
    return btoa(binString);
}

function get(href, elem) {
    c2s_promise_top = cb_request(c2s_promise_top, get_request(href), elem);
}

function post(href, data, elem) {
    c2s_promise_top = cb_request(c2s_promise_top, post_request(href, data), elem);
}

function upload(href, file, elem) {
    c2s_promise_top = cb_request(c2s_promise_top, upload_request(href, file), elem);
}

function poll_request(source) {
    return new Request(source.href, {
	mode: "same-origin",
	cache: "no-store",
	headers: {"x-requested-with": "XMLHttpRequest", "x-theater-version": source.version},
	credentials: "same-origin"
    });
}
async function poll(source) {
    var promise;
    if (source.in_progress)
	return;

    source.in_progress = true;
    promise = fetch(poll_request(source));

    while (promise) {
	try {
	    let response = await promise;
	    if (response.status == 200) {
		let text_promise = response.text();
		source.version = response.headers.get("x-theater-version");
		promise = fetch(poll_request(source));
		let text = await text_promise;
		let template = document.createElement("template");
		template.innerHTML = text;
		add_content(template.content);
		repaint();
	    } else if (response.status == 204) {
		// 204: no content may contain redirect
		let loc = response.headers.get("x-redirect-location");
		// read the text even where there is none fo safety
		let text = await response.text();
		if (loc) {
		    // after this everything is reset so I don't need to clean up
		    console.info("redirecting to: " + loc);
		    promise = null;
		    location = loc;
		} else {
		    promise = fetch(poll_request(source));
		}
	    } else if (response.status == 410) {
		// 410: gone means that the theater is closed, keep pretending in_progress
		// read the text even where there is none fo safety
		let text = await response.text();
		console.info("Theater is gone");
		return;
	    } else if (response.status >= 400) {
		// in error state er return from the loop but user interaction can re-enter
		// read the text even where there is none fo safety
		let text = await response.text();
		console.error("Fetch failed with status: " + response.status);
		break;
	    }
	} catch (err) {
	    console.error("Fetch failed with error: " + err );
	    break;
	}
    }
    source.in_progress = false;
}

document.addEventListener("visibilitychange", (e) => {
    if (!document.hidden) {
	// polling was prabably stopped due to previous hide or other things
	if (polling_source)
	    poll(polling_source);
    }
});

document.addEventListener("DOMContentLoaded", initial_paint);

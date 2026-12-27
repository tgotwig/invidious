'use strict';
// Page "Recommended". It also works without this script: the buttons are normal
// forms, and the next page is a normal link.

(function () {
    var data = JSON.parse(document.getElementById('recommendations_data').textContent);
    var grid = document.getElementById('recommendations');

    function post(action, params, on_error) {
        params.set('csrf_token', data.csrf_token);
        helpers.xhr('POST', action + '&redirect=false', {payload: params.toString()}, {onNon200: on_error});
    }

    function all_cards() {
        return Array.from(grid.querySelectorAll('.recommendation'));
    }

    // -------------------
    //  Buttons of a video
    // -------------------

    // Only one menu is open, and a click next to it closes it
    document.addEventListener('click', function (event) {
        document.querySelectorAll('.recommendation-menu[open]').forEach(function (menu) {
            if (!menu.contains(event.target)) menu.open = false;
        });
    });

    document.addEventListener('keydown', function (event) {
        var menu = event.key === 'Escape' && document.querySelector('.recommendation-menu[open]');
        if (!menu) return;
        menu.open = false;
        menu.querySelector('summary').focus();
    });

    grid.addEventListener('submit', function (event) {
        if (!event.submitter) return; // very old browser: use the normal form
        event.preventDefault();

        var form = event.target;
        var action = event.submitter.getAttribute('formaction');
        var is_channel = action.includes('action=hide_channel');
        var card = form.closest('.recommendation');
        form.parentNode.open = false;

        // The other videos of a hidden channel disappear, too
        var others = !is_channel ? [] : all_cards().filter(function (other) {
            return other !== card && other.dataset.ucid === card.dataset.ucid;
        });

        var content = card.firstElementChild;
        var note = document.createElement('div');
        var undo = document.createElement('button');
        note.className = 'h-box';
        note.appendChild(document.createElement('div')).className = 'recommendation-undo';
        note.firstChild.appendChild(document.createElement('span')).textContent = is_channel ? data.channel_hidden : data.video_hidden;
        undo.className = 'pure-button pure-button-secondary';
        undo.textContent = data.undo;
        note.firstChild.appendChild(undo);

        function set_hidden(hidden) {
            others.forEach(function (other) { other.style.display = hidden ? 'none' : ''; });
            content.style.display = hidden ? 'none' : '';
            if (hidden) card.appendChild(note);
            else note.remove();
        }

        undo.onclick = function () {
            set_hidden(false);
            post(action.replace('action=hide_', 'action=show_'), new URLSearchParams(), function () { set_hidden(true); });
        };

        set_hidden(true);
        undo.focus({preventScroll: true});
        post(action, new URLSearchParams(new FormData(form)), function () { set_hidden(false); });
    });

    if (!('IntersectionObserver' in window)) return;

    // -------------------
    //  Impressions
    // -------------------

    // Videos that were on the screen for a second, but got no click, go down in the next list
    var seen = [];
    var timers = {};

    var card_observer = new IntersectionObserver(function (entries) {
        entries.forEach(function (entry) {
            var id = entry.target.dataset.id;
            clearTimeout(timers[id]);
            if (!entry.isIntersecting) return;

            timers[id] = setTimeout(function () {
                card_observer.unobserve(entry.target);
                seen.push(id);
            }, 1000);
        });
    }, {threshold: 0.6});

    function send_seen() {
        if (!seen.length) return;
        var params = new URLSearchParams({csrf_token: data.csrf_token, ids: seen.join(',')});
        navigator.sendBeacon('/recommendation_ajax?action=shown&redirect=false', params);
        seen = [];
    }

    document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'hidden') send_seen();
    });
    addEventListener('pagehide', send_seen);

    // -------------------
    //  Endless scrolling
    // -------------------

    var pages = 1;
    var loading = null;

    function next_link() {
        return document.querySelector('.page-next-container a');
    }

    function load_next_page() {
        if (loading) return loading;

        loading = fetch(next_link().href).then(function (response) {
            if (!response.ok) throw new Error(response.status);
            return response.text();
        }).then(function (html) {
            var next_page = new DOMParser().parseFromString(html, 'text/html');
            next_page.querySelectorAll('.recommendation').forEach(function (card) {
                // Only possible if the list was too old and the server made a new one
                if (grid.querySelector('[data-id="' + card.dataset.id + '"]')) return;
                grid.appendChild(card);
                card_observer.observe(card);
            });
            document.querySelector('.page-next-container').replaceWith(next_page.querySelector('.page-next-container'));
            pages++;
            loading = null;
            link_observer.disconnect();
            if (next_link()) link_observer.observe(next_link());
            return true;
        }).catch(function () {
            // Give up, the user can still click on the link
            link_observer.disconnect();
            loading = null;
            return false;
        });
        return loading;
    }

    var link_observer = new IntersectionObserver(function (entries) {
        if (entries.some(function (entry) { return entry.isIntersecting; })) load_next_page();
    }, {rootMargin: '1200px'});

    all_cards().forEach(function (card) { card_observer.observe(card); });

    // Before the user opens a video, the address gets the id of this list, so that "back" shows
    // the same list at the same place. Without the id, "reload" brings new videos.
    var address = new URL(location.href);

    document.addEventListener('click', function (event) {
        var new_tab = event.metaKey || event.ctrlKey || event.shiftKey;
        if (new_tab || !event.target.closest('a')) return;
        address.searchParams.set('list', data.list);
        history.replaceState({list: data.list, pages: pages, scroll: scrollY}, '', address);
    });
    addEventListener('pageshow', function () {
        address.searchParams.delete('list');
        history.replaceState(history.state, '', address);
    });

    // After "back" the browser often only knows the first page
    var state = history.state;
    if (state && state.list === data.list && state.pages > 1) {
        (function restore(success) {
            if (success && pages < state.pages && next_link()) load_next_page().then(restore);
            else scrollTo(0, state.scroll);
        })(true);
    }
    if (next_link()) link_observer.observe(next_link());
})();

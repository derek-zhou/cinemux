# Multiplex

Multiplex is a web application framework written in Elixir. It depends on Plug, and can be used together with Phoenix.

## Installation

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `multiplex` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:multiplex, "~> 0.1.0"}
  ]
end
```

Documentation can be generated with [ExDoc](https://github.com/elixir-lang/ex_doc)
and published on [HexDocs](https://hexdocs.pm). Once published, the docs can
be found at <https://hexdocs.pm/multiplex>.

## Clustered Single Page Application

In the beginning, there is Single Page Application (SPA). A SPA ia an application located in one URL and all user interaction within the application will not change the location of the page. A SPA is great until it become so complex that it would be nice to have bookmark-able multiple entry points. Then, it bacomes a MPA.

A Multiple Page Application (MPA) is an application spanning multiple URLs. To stay within the application and give user the illusion of page changing, MPA use the history API to manipulate the location bar and fix the behavior of back/forward buttons with javascript. The good thing is that now we have multiple bookmark-able entry points. However, there is still corner cases where back/forward button give unexpected behavior. The problem is that under a MPA, the user naively assumes the back/forward button will travel in time, which is impossible in reality. Any approximation will have some fall out cases.

In comparision, a Clustered Single Page Application (CSPA) is just multiple SPAs hosted on the same domain, sharing one backend (backend logic, in memory state, database, etc). It does not use the history API; to go from one page to another, one simply follow a link. Bookmarking and back/forward buttons work in the same way as the static web. The dowmside is that when navigation happen, the client state is lost. Therefore, for the sake of user experience, a CSPA must minimize client state and use server side state as much as possible.

Multiplex is designed as a framework to build CSPAs.

## Design

A Multiplex application consists of multiple resources, each identified by a URL without the query part. Each resource may support some or all access methods:

* GET from the browser for the initial loading. Mandatory.
* GET from the javascript through fetch. It can be used to augment the page content after initial load.
* POST from the javascript through fetch. It can be used to augment the page content after initial load.

Rendering is done at the server side; html parts are assembled at the client side. There are 2 types of resources: A stateless one which is called a Scene, and a Stateful one which is called a Theater. Resources can be composed together: A Scene or a Theater can be built on top of a base Scene. More advanced composition is possible but is currently untested. When 2 resources are composed together, the uppper layer will occlude divs from the lower layer with the same id. 

### Theater

Theaters are GenServers with a callback module. They are at the heart of all interactive and real time functionalities. After initial loading, the user interacts with the theater mainly though POSTs and the theater mutate the html through a parallel long poll loop. A theater may host more than one visitors (seats), as distinguished by cookie session, at the same time. The theater hold theater wide states and per seat states so each seat may see customized content. Theaters can also be further dived into 2 types:

* Static theaters. They are started by the application supervision tree and live throughout the whole life of the application. They are best used to implement limited and well known resources, like a dashboard.
* Dynamic theaters. They are started on demand and will quit after an idle period. They can be further divided into 2 types by the ways they are started:
** Public theaters. The first access to the URL starts it automatically. The URL must contains everything needed to start the theater. 
** Private theaters. They cannot be started by first visit and must be started by explicit booting with additional data. Typically they are booted and redirected to by another Theater or Scene. The URL can be randomly generated.

To navigate to a static or public theater, one simply follows a link. To navigate to a private theater, one must interact with the server first to boot the private theater, then navigate or be redirected to it. 

4 fetch based accesses to a running theater are defined:

* GET with a version embedded in the headers. This is a long poll: I have page version X.Y, what is the latest? The theater will reply with rendered html patch once states are updated. 
* GET with a query string. This is mainly for side effects such as booting another theater and redirect to it. GETs cannot mutate state of the theater.
* POST with params (either from a form or programably). This is the main way to interact with the theater. There will be no content from the reply; however, the theater-wide states and the per-seat state may be mutated and any page update will be delivered through the long poll.
* POST with opaque body. This is mainly to implement file upload. The possible outcomes are similar to the form POST. 

### Named DIVs

As mentioned before, composition of scene/theater is done by upper layer occluding part of the lower layer through DIVs with the same ids. Named DIVs have other functionalities too. Multiplex does not implement full DOM diffing and patching; it only keep track of DIVs with ids and replace each one wholesale when needed. A Scene renders and sends a html diff with the updated named DIVs and the client side will apply the patch. A Theater maintains states and compute the whole DOM each time then the html diff as needed, so the programmer will not worry about differential rendering.

There are 2 kinds of named DIVs:

* A Splice DIV is just a DIV with an id.
* A Shadow DIV is also a shadow root, and provide a clean slate for styling.

During the initial loading, the DOM is assembled server side and broke down client side to a part library for future updates. In incremental update mode, the Scene/Theater send html patches and the client side update the part library and re-assemble the DOM. Initial loading works even when javascript is disabled. There is no hydration step or double rendering as found in other frameworks.

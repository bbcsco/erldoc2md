%% SPDX-License-Identifier: Apache-2.0
%%
%% Copyright 2025 Cisco Systems, Inc. and/or its affiliates
%%
%% Licensed under the Apache License, Version 2.0 (the "License");
%% you may not use this file except in compliance with the License.
%% You may obtain a copy of the License at
%%
%%     http://www.apache.org/licenses/LICENSE-2.0
%%
%% Unless required by applicable law or agreed to in writing, software
%% distributed under the License is distributed on an "AS IS" BASIS,
%% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
%% See the License for the specific language governing permissions and
%% limitations under the License.
%%
-module(erldoc2md).
-moduledoc """
Extract documentation from BEAM into Markdown files.

[EEP-48](https://www.erlang.org/eeps/eep-0048) standardizes inclusion of
documentation in the BEAM files, allowing one to access it from the Erlang
shell's help commands. You can now extract this information into Markdown
files for further processing or presenting it in another way, such as
publishing on the web.

One Markdown file is generated for each specified module, in a manner similar
to the `edoc` application. The files use the ExDoc Markdown variant. In
particular, cross-link references use the backtick format:

```
[type_name](`t:another_module:exported_type/0`)
```

You can instruct the system to generate Markdown anchor links instead, but
be aware that the setting only affects generated links (not those already
present in the text) and that different Markdown conversion systems may use
different, incompatible slug generation algorithms. See `document_module/2`
for relevant options.

As EEP-48 chunks may include only partial type information, the system can
obtain additional signatures via debug information or source code, as
available.
""".

-export([
    application/1,
    application/2,
    app_modules/1,
    document_module/2,
    modules/1,
    modules/2,
    overview/2,
    overview/3,
    unittest_document_test/0
]).


-define(DEFAULT_DIR, "doc").
-define(DEFAULT_EXTRACT_TYPES, true).
-define(DEFAULT_INDEX, list).
-define(DEFAULT_LANG, <<"en">>).
-define(DEFAULT_LINK_EXDOC, true).
-define(DEFAULT_SOURCE_SUFFIX, ".erl").
-define(DEFAULT_TYPE_LINKS, internal).


-define(EHTML, <<"application/erlang+html">>).
-define(OVERVIEW_CANDIDATES, [
        {"src/overview", ".md"},
        {"src/overview", ".edoc"},
        {"overview", ".md"},
        {"overview", ".edoc"}
    ]).
-define(OVERVIEW_MD, "overview.md").
-define(SRCDIR, "src").


-include_lib("kernel/include/eep48.hrl").

-ifdef(TEST).
-include_lib("eunit/include/eunit.hrl").
-endif.



-doc """
Same as `application/2`, with default options.
""".
-spec application(App) -> 'ok' | {'error', Reason} when
        App :: atom(),
        Reason :: 'bad_app' | term().

application(App) ->
    application(App, []).

-doc """
Document an application by searching for and converting the overview document
and individual application modules.

See `app_modules/1`, `modules/2` and `overview/2` for details.
""".
-spec application(App, Opts) -> 'ok' | {'error', Reason} when
        App :: atom(),
        Opts :: proplists:proplist(),
        Reason :: 'bad_app' | term().

application(App, Opts) ->
    case code:lib_dir(App) of
        {error, bad_name} -> {error, bad_app};
        AppDir ->
            case overview(App, Opts) of
                ok ->
                    Modules = app_modules(App),
                    Opts2 = Opts ++ [
                        {application, App},
                        {app_dir, AppDir}
                    ],
                    modules(Modules, Opts2);
                {error, Reason} -> {error, Reason}
            end
    end.


-doc """
Search for available modules that belong to the specified application.
""".
-spec app_modules(App) -> [module()] | {'error', Reason} when
        App :: atom(),
        Reason :: 'bad_app'.

app_modules(App) ->
    case code:lib_dir(App) of
        {error, bad_name} -> {error, bad_app};
        AppDir ->
            Dir = AppDir ++ "/",
            Matching = lists:filter(
                fun({_Module, Filename, _Loaded}) ->
                    case Filename of
                        Fn when is_list(Fn) ->
                            lists:prefix(Dir, Fn);
                        _ -> false
                    end
                end,
                code:all_available()
            ),
            [list_to_atom(E) || {E, _, _} <- Matching]
    end.


codedoc_to_md(Doc, <<"text/markdown">>, _Opts) -> Doc;

codedoc_to_md(Doc, ?EHTML, Opts) ->
    App = proplists:get_value(application, Opts, none),
    Module = proplists:get_value(module, Opts),
    edoc_html_to_markdown:convert_html(App, Module, Doc).


-doc """
Generate documentation for a single module.

Module must have EEP-48 Docs chunk available for reading by `code:get_doc/1`.

Since EEP-48 does not standardize including typing information, the code
searches for type and function signatures in the BEAM `debug_info` chunk and
module Erlang sources if available (in this order).

Modules may contain signatures also as module's `types` or individual
item's `signature` metadata property. These are used if module source or
debug information is not available (or extraction is disabled).

Options:

    - `{extract_types, boolean()}`: Try to extract signatures from module
      debug and Erlang sources.
      Default: ?DEFAULT_EXTRACT_TYPES

    - `{index, none|list|summary}`: Include a short overview list or summary
      of items at section start.
      Default: ?DEFAULT_INDEX

    - `{lang, binary()}`: Preferred language to select from Docs chunk.
      See [EEP-48](https://www.erlang.org/eeps/eep-0048).
      Default: ?DEFAULT_LANG

    - `{lang_b, binary()}`: Backup language to use if preferred is not
      available. If backup is also missing, the item is not documented at all.
      See `lang` option.
      Default: ?DEFAULT_LANG

    - `{link_exdoc, boolean()}`: Create links to other types in ExDoc format.
      Default: ?DEFAULT_LINK_EXDOC

    - `{source_path, string()}`: Path to search for module source.

    - `{source_suffix, string()}`: Suffix of module source file.
      Default: ?DEFAULT_SOURCE_SUFFIX

    - `{type_links, none|internal|all}`: Append links to types used in
      signatures. `internal` denotes types from currently processing modules,
      e.g. an application.
      Default: ?DEFAULT_TYPE_LINKS
""".
-spec document_module(Module, Opts) -> Doc | {'error', Reason} when
        Module :: module(),
        Opts :: proplists:proplist(),
        Doc :: iolist() | 'hidden' | 'none',
        Reason :: term().

document_module(Module, Opts) ->
    DoTypes = proplists:get_value(extract_types, Opts,
                                  ?DEFAULT_EXTRACT_TYPES),
    case code:get_doc(Module) of
        {ok, Docs} ->
            Opts2 = Opts ++ [
                {module, Module},
                {src_format, Docs#docs_v1.format}
            ],
            case Docs#docs_v1.module_doc of
                hidden -> hidden;
                ModuleDoc ->
                    Metadata = Docs#docs_v1.metadata,
                    SrcPath = maps:get(source_path, Metadata, none),
                    Specs = case DoTypes of
                        true -> read_types(Module, SrcPath, Opts);
                        _ -> none
                    end,
                    Specs2 = case Specs of
                        none -> maps:get(types, Metadata, #{});
                        _ -> Specs
                    end,
                    [join_sections([
                        gen_module(Module, ModuleDoc, Metadata, Opts2),
                        gen_items(type, Docs#docs_v1.docs, Specs2, Opts2),
                        gen_items(function, Docs#docs_v1.docs, Specs2, Opts2)
                    ]), "\n"]
            end;
        {error, missing} -> none;
        {error, Reason} -> {error, Reason}
    end.


gen_items(Kind, AllEntries, Specs, Opts) ->
    Entries = lists:filter(
        fun(X) ->
            {EntryKind, _, _} = element(1, X),
            Doc = element(4, X),
            (EntryKind =:= Kind) andalso (Doc =/= hidden)
        end,
        AllEntries
    ),
    Sorted = lists:sort(Entries),
    Items = [gen_items_entry(Kind, E, Specs, Opts) || E <- Sorted],
    Index = case proplists:get_value(index, Opts, ?DEFAULT_INDEX) of
        summary -> join_sections([element(1, E) || E <- Items]);
        list -> lists:join("\\\n", [lists:nth(1, element(1, E)) || E <- Items]);
        none -> [];
        _ -> erlang:error({bad_option, index})
    end,
    Details = join_sections([element(2, E) || E <- Items]),
    case Items of
        [] -> [];
        _ -> join_sections([
                make_title(section, Kind, Opts),
                Index,
                Details
            ])
    end.


gen_items_entry(Kind, Item, Specs, Opts) ->
    {{_Kind, Name, Arity}, _Anno, Signature, DocMap, Metadata} = Item,
    Doc = case mddoc(Kind, DocMap, Opts) of
        none -> [];
        hidden -> [];
        Bin when is_binary(Bin) -> Bin
    end,
    Link = make_item_link(Kind, Name, Arity, Signature, Opts),
    LinkSummary = case make_summary(Doc) of
        none -> [];
        S -> <<" - ", S/binary>>
    end,
    NameArity = atom_to_list(Name) ++ "/" ++ integer_to_list(Arity),
    Title = make_title(item, NameArity, Opts),
    Spec = maps:get(signature, Metadata,
                    maps:get(NameArity, Specs, none)),
    Sig = make_spec(Signature, Spec, Opts),
    {
        [Link, LinkSummary],
        join_sections([Title, Sig, Doc])
    }.


gen_module(Module, ModuleDoc, Metadata, Opts) ->
    Title = make_title(module, atom_to_list(Module), Opts),
    Text = case mddoc(module, ModuleDoc, Opts) of
        none -> [];
        Value -> Value
    end,
    Bs = [atom_to_list(E) || E <- maps:get(behaviours, Metadata, [])],
    Behaviours = case Bs of
        [] -> [];
        _ -> ["**Behaviours**: ", lists:join(", ", Bs)]
    end,
    join_sections([Title, Text, Behaviours]).



join_sections([]) -> [];
join_sections([[] | Rest]) -> join_sections(Rest);
join_sections([Head | Rest]) ->
    join_sections(Head, Rest).

join_sections(Text, [[] | Rest]) ->
    join_sections(Text, Rest);
join_sections(Text, [Head | Rest]) ->
    join_sections([Text, <<"\n\n">>, Head], Rest);
join_sections(Text, []) ->
    Text.


make_item_link(Type, Opts) ->
    Sig = case Type of
        {Module, TypeName, Arity} ->
            Name = {Module, TypeName},
            lists:concat([Module, ":", TypeName, "()"]);
        {Name, Arity} ->
            lists:concat([Name, "()"])
    end,
    make_item_link(type, Name, Arity, [Sig], Opts).


make_item_link(Kind, Name, Arity, Signature, Opts) ->
    Exdoc = proplists:get_value(link_exdoc, Opts,
                                ?DEFAULT_LINK_EXDOC),
    Sig = lists:flatten(lists:join(" ", Signature)),
    Text = string:replace(Sig, "_", "\\_", all),
    Target = case Exdoc of
        true ->
            Prefix = case Kind of
                type -> "t:";
                function -> "";
                callback -> "c:";
                _ -> erlang:error(badarg)
            end,
            case Name of
                {Module, TypeName} ->
                    ModulePref = lists:concat([Module, ":"]);
                TypeName ->
                    ModulePref = ""
            end,
            lists:concat(["`", Prefix, ModulePref, TypeName, "/", Arity, "`"]);
        false ->
            case Name of
                {Module, TypeName} ->
                    ModulePref = lists:concat([Module, ".md"]);
                TypeName ->
                    ModulePref = ""
            end,
            lists:concat([ModulePref, "#", TypeName, Arity])
    end,
    [ "[", Text, "](", Target, ")" ].


make_spec(Sig, none, _) ->
    make_spec_code(lists:join(" ", Sig));

make_spec(_, Specs, Opts) ->
    Sig = [list_to_binary(erl_pp:form(E)) || E <- Specs],
    Code = make_spec_code(lists:join("\n", Sig)),
    TypeLinks = proplists:get_value(type_links, Opts,
                                    ?DEFAULT_TYPE_LINKS),
    LinkToModules = proplists:get_value(link_modules, Opts, []),
    SpecTypes = make_spec_types(Specs),
    Types = case TypeLinks of
        all -> SpecTypes;
        internal ->
            lists:filter(
                fun(E) ->
                    case E of
                        {Module, _, _} -> lists:member(Module, LinkToModules);
                        _ -> true
                    end
                end,
                SpecTypes
            );
        none -> [];
        _ -> erlang:error({bad_option, type_links})
    end,
    Links = [make_item_link(E, Opts) || E <- Types],
    LinksMd = case Links of
        [] -> [];
        _ ->
            ["Related types: ", lists:join(", ", Links)]
    end,
    join_sections([Code, LinksMd]).



make_spec_types(Specs) ->
    lists:uniq(
        lists:sort(
            lists:flatten(
                make_spec_types(Specs, [])
            )
        )
    ).

make_spec_types(L, Acc) when is_list(L) ->
    lists:foldl(fun make_spec_types/2, Acc, L);

make_spec_types({attribute, _, Kind, Def}, Acc) ->
    case Kind of
        A when
            A =:= type;
            A =:= opaque;
            A =:= nominal;
            A =:= spec;
            A =:= callback
            -> make_spec_types(element(2, Def), Acc);
        _ -> Acc
    end;

make_spec_types({type, _, Kind, Def}, Acc) ->
    case Kind of
        A when
            A =:= 'fun';
            A =:= product;
            A =:= bounded_fun;
            A =:= constraint;
            A =:= list;
            A =:= map;
            A =:= tuple;
            A =:= union
            -> make_spec_types(Def, Acc);
        _ -> Acc
    end;

make_spec_types({ann_type, _, Def}, Acc) ->
    make_spec_types(Def, Acc);
make_spec_types({atom, _, _}, Acc) ->
    Acc;
make_spec_types({char, _, _}, Acc) ->
    Acc;
make_spec_types({integer, _, _}, Acc) ->
    Acc;
make_spec_types({op, _, _, _}, Acc) ->
    Acc;
make_spec_types({op, _, _, _, _}, Acc) ->
    Acc;
make_spec_types({remote_type, _, Def}, Acc) ->
    case Def of
        [{atom, _, Module}, {atom, _, Name}, SubDef] ->
            [{Module, Name, length(SubDef)}, Acc];
        _ -> Acc
    end;
make_spec_types({var, _, _}, Acc) ->
    Acc;
make_spec_types({user_type, _, Name, Def}, Acc) ->
    make_spec_types(Def, [{Name, length(Def)}, Acc]);

make_spec_types(any, Acc) ->
    Acc.



make_spec_code(Code) ->
    [ "```erlang\n", string:trim(Code), "\n```" ].


make_summary([]) -> none;
make_summary(Doc) ->
    [First | _] = string:split(to_string([Doc]), "\n\n", leading),
    list_to_binary(First).


make_title(module, Value, Opts) ->
    make_title(module, "# Module ", Value, Opts);

make_title(section, type, Opts) ->
    make_title(type, "## Types", "", Opts);

make_title(section, function, Opts) ->
    make_title(function, "## Functions", "", Opts);

make_title(item, Value, Opts) ->
    make_title(item, "### ", Value, Opts).

make_title(Kind, DefaultPrefix, Title, Opts) ->
    Prop = list_to_atom("title_" ++ atom_to_list(Kind)),
    Prefix = proplists:get_value(Prop, Opts, DefaultPrefix),
    list_to_binary(Prefix ++ Title).


mddoc(_Kind, hidden, _Opts) -> hidden;
mddoc(_Kind, none, _Opts) -> none;
mddoc(Kind, DocMap, Opts) when is_map(DocMap) ->
    Lang = proplists:get_value(lang, Opts, ?DEFAULT_LANG),
    LangB = proplists:get_value(lang_b, Opts, ?DEFAULT_LANG),
    Doc = case maps:get(Lang, DocMap, none) of
        none -> maps:get(LangB, DocMap, none);
        Value -> Value
    end,
    case Doc of
        none -> none;
        _ ->
            Format = proplists:get_value(src_format, Opts),
            Md = codedoc_to_md(Doc, Format, Opts),
            tweak_doc(Kind, Md, Opts)
    end.



-doc """
Same as `modules/2`, with default options.
""".
-spec modules(Modules) -> 'ok' | {'error', Reason} when
    Modules :: [module()],
    Reason :: term().

modules(Modules) ->
    modules(Modules, []).

-doc """
Create a file for each specified module, containing the module documentation
in Markdown format.

Options:

    - `{dir, string()}`: Output directory.
      Default: ?DEFAULT_DIR

    - `{modules_prefix, string()}`: Only document modules starting with this
      prefix.

    - `{modules_skip, [atom()]}`: Do not document listed modules.

For additional options see `document_module/2`.
""".
-spec modules(Modules, Opts) -> 'ok' | {'error', Reason} when
    Modules :: [module()],
    Opts :: proplists:proplist(),
    Reason :: term().

modules(Modules, Opts) ->
    OutDir = proplists:get_value(dir, Opts, ?DEFAULT_DIR),
    Skip = proplists:get_value(modules_skip, Opts, []),
    Prefix = proplists:get_value(modules_prefix, Opts, undefined),
    Ms = lists:filter(
        fun(E) ->
            MatchSkip = case Skip of
                SkipList when is_list(SkipList) ->
                    lists:member(E, SkipList);
                _ -> true
            end,
            MatchPrefix = case Prefix of
                MP when is_list(MP) ->
                    lists:prefix(Prefix, atom_to_list(E));
                _ -> true
            end,
            MatchPrefix and not MatchSkip
        end,
        Modules
    ),
    Opts2 = Opts ++ [ {link_modules, Ms} ],
    write_modules(Ms, Opts2, OutDir).


-doc """
Same as `overview/3`, using `code:lib_dir/1` to find application directory.
""".
-spec overview(App, Opts) -> 'ok' | {'error', Reason} when
        App :: atom(),
        Opts :: proplists:proplist(),
        Reason :: 'bad_app' | term().

overview(App, Opts) ->
    case code:lib_dir(App) of
        {error, bad_name} -> {error, bad_app};
        AppDir ->
            Dir = proplists:get_value(src, Opts, AppDir),
            overview(App, Dir, Opts)
    end.

-doc """
Search for and copy an overview file from the specified directory or its
"?SRCDIR" subdirectory.

If the file is in `edoc` format, edoc is used to convert it to Markdown first.

Options:

    - `{dir, string()}`: Output directory. Default: ?DEFAULT_DIR
""".
-spec overview(App, Dir, Opts) -> 'ok' | {'error', Reason} when
        App :: atom(),
        Dir :: file:filename(),
        Opts :: proplists:proplist(),
        Reason :: 'bad_app' | term().

overview(App, Dir, Opts) ->
    File = lists:search(
        fun({Name, Suffix}) ->
            filelib:is_file(filename:join(Dir, Name ++ Suffix))
        end,
        ?OVERVIEW_CANDIDATES
    ),
    case File of
        {value, {Name, Suffix}} ->
            OutDir = proplists:get_value(dir, Opts, ?DEFAULT_DIR),
            Out = filename:join(OutDir, ?OVERVIEW_MD),
            Src = filename:join(Dir, Name ++ Suffix),
            case read_overview(Suffix, Src, App) of
                {ok, Md} ->
                    write_file(Out, tweak_doc(overview, Md, Opts));
                {error, Reason} -> {error, Reason}
            end;
        false -> ok
    end.


read_overview(".edoc", Filename, App) ->
    Env = edoc_lib:get_doc_env(App, app_modules(App), []),
    case edoc_extract:file(Filename, overview, Env, []) of
        {ok, Tags} ->
            Xml = edoc_data:overview(atom_to_list(App), Tags, Env, []),
            Ehtml = edoc_layout_chunks:overview(Xml, [{source, Filename}]),
            Md = edoc_html_to_markdown:convert_html(App, overview, Ehtml),
            {ok, Md};
        {error, Reason} -> {error, Reason}
    end;

read_overview(".md", Filename, _) ->
    file:read_file(Filename).


read_syntax_from_beam(Module) ->
    case code:get_object_code(Module) of
        error -> none;
        {_, Binary, _} ->
            case beam_lib:chunks(Binary, [abstract_code]) of
                {ok, {_, [{abstract_code, {_, Source}}]}} ->
                    Source;
                _ -> none
            end
    end.


read_syntax_from_source(Module, SrcPath, Opts) ->
    Dirs = [
        proplists:get_value(src, Opts, none),
        proplists:get_value(app_dir, Opts, none),
        filename:join(proplists:get_value(app_dir, Opts, "."), ?SRCDIR),
        ?SRCDIR,
        "."
    ],
    Dirs2 = lists:filter(fun is_list/1, Dirs),
    Suffix = proplists:get_value(source_suffix, Opts,
                                 ?DEFAULT_SOURCE_SUFFIX),
    Name = atom_to_list(Module) ++ Suffix,
    Files = [filename:join(E, Name) || E <- Dirs2],
    Files2 = case SrcPath of
        none -> Files;
        _ -> [filename:join(SrcPath, Name) | Files]
    end,
    File = lists:search(fun filelib:is_file/1, Files2),
    case File of
        {value, Filename} ->
            try edoc:read_source(Filename, Opts)
            catch _:_ -> none
            end;
        false -> none
    end.


read_types(Module, SrcPath, Opts) ->
    Source = case read_syntax_from_beam(Module) of
        none -> read_syntax_from_source(Module, SrcPath, Opts);
        Value -> Value
    end,
    case Source of
        none -> none;
        _ ->
            Items = [read_types_entry(E) || E <- Source],
            Filtered = lists:filter(fun is_tuple/1, Items),
            Sorted = lists:sort(Filtered),
            maps:groups_from_list(
                fun(E) -> element(1, E) end,
                fun(E) -> element(3, E) end,
                Sorted
            )
    end.


read_types_entry(Item) ->
    case Item of
        {attribute, Anno, A, Def} when
                                    A =:= type;
                                    A =:= opaque;
                                    A =:= nominal ->
            Name = atom_to_list(element(1, Def)),
            {Name ++ "/0", Anno, Item};
        {attribute, Anno, A, {Def, _}} when
                                        A =:= spec;
                                        A =:= callback ->
            NameParts = case Def of
                {_, Name, Arity} -> [Name, "/", Arity];
                {Name, Arity} -> [Name, "/", Arity]
            end,
            {lists:concat(NameParts), Anno, Item};
        _ -> none
    end.



to_string([]) -> "";
to_string([Head | Rest]) ->
    binary_to_list(Head) ++ to_string(Rest).



tweak_doc(Kind, Md, Opts) ->
    TweakCb = proplists:get_value(tweak_cb, Opts, none),
    case TweakCb of
        none -> Md;
        _ when is_function(TweakCb, 3) ->
            TweakCb(Kind, Md, Opts);
        _ ->
            erlang:error({bad_option, tweak_cb})
    end.


-doc false.
unittest_document_test() ->
    document_module(eunit, []).



write_file(Filename, Text) ->
    case filelib:ensure_dir(Filename) of
        ok -> file:write_file(Filename, Text);
        {error, Reason} -> {error, Reason}
    end.


write_modules([], _Opts, _OutDir) -> ok;
write_modules([Head | Rest], Opts, OutDir) ->
    File = filename:join([OutDir, atom_to_list(Head) ++ ".md"]),
    R = case document_module(Head, Opts) of
        {error, Reason} -> {error, Reason};
        none -> ok;
        hidden -> ok;
        Content -> write_file(File, Content)
    end,
    case R of
        ok -> write_modules(Rest, Opts, OutDir);
        {error, Reason2} -> {error, Reason2}
    end.

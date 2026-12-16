package core

import (
	"fmt"

	"go.yaml.in/yaml/v3"
)

// Only the host overlay can supply the template. Never replace a subscription's
// own GLOBAL or use include-all-proxies for a populated list (it sorts by name).
func applyGlobalOverlay(root *yaml.Node) {
	var group *yaml.Node
	for i := 0; i+1 < len(root.Content); i += 2 {
		if root.Content[i].Value == "x-xboard-global" {
			group = root.Content[i+1]
			root.Content = append(root.Content[:i], root.Content[i+2:]...)
			break
		}
	}
	if group == nil || group.Kind != yaml.MappingNode {
		return
	}
	groups := &yaml.Node{Kind: yaml.SequenceNode}
	if existing := resolveAlias(mappingValue(root, "proxy-groups")); existing != nil && !isNull(existing) {
		if existing.Kind != yaml.SequenceNode {
			return
		}
		for _, entry := range existing.Content {
			name := resolveAlias(mappingValue(resolveAlias(entry), "name"))
			if name != nil && name.Value == globalProxyName {
				return
			}
		}
		groups.Content = append(groups.Content, existing.Content...)
	}
	names := globalRuntimeNames(root, groups)
	if len(names.Content) == 0 {
		setMappingValue(group, "include-all-proxies", &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!bool", Value: "true"})
	} else {
		setMappingValue(group, "proxies", names)
	}
	groups.Content = append(groups.Content, group)
	setMappingValue(root, "proxy-groups", groups)
}

func globalRuntimeNames(root, groups *yaml.Node) *yaml.Node {
	names := &yaml.Node{Kind: yaml.SequenceNode}
	proxies := resolveAlias(mappingValue(root, "proxies"))
	if proxies == nil || proxies.Kind != yaml.SequenceNode || len(proxies.Content) == 0 {
		return names
	}
	var reserved *yaml.Node
	for _, entry := range proxies.Content {
		entry = resolveAlias(entry)
		if name := resolveAlias(mappingValue(entry, "name")); name != nil {
			if name.Value == globalProxyName {
				reserved = entry
			}
			names.Content = append(names.Content, globalString(name.Value))
		}
	}
	if reserved == nil {
		return names
	}
	used := make(map[string]bool)
	for _, name := range names.Content {
		used[name.Value] = true
	}
	for _, entry := range groups.Content {
		if name := resolveAlias(mappingValue(resolveAlias(entry), "name")); name != nil {
			used[name.Value] = true
		}
	}
	name := "GLOBAL (全局)"
	for i := 2; used[name]; i++ {
		name = fmt.Sprintf("GLOBAL (全局)·%d", i)
	}
	setMappingValue(reserved, "name", globalString(name))
	replaceGlobalMember(names, name)
	for _, proxy := range proxies.Content {
		replaceGlobalReference(resolveAlias(proxy), "dialer-proxy", name)
	}
	for _, g := range groups.Content {
		g = resolveAlias(g)
		replaceGlobalList(g, "proxies", name)
		replaceGlobalReference(g, "default-selected", name)
		replaceGlobalReference(g, "empty-fallback", name)
	}
	return names
}

func globalString(value string) *yaml.Node {
	return &yaml.Node{Kind: yaml.ScalarNode, Tag: "!!str", Value: value}
}

func replaceGlobalList(group *yaml.Node, key, name string) {
	list := resolveAlias(mappingValue(group, key))
	if list == nil || list.Kind != yaml.SequenceNode {
		return
	}
	for _, entry := range list.Content {
		if resolveAlias(entry).Value == globalProxyName {
			// A shared YAML list may also be used outside this group.
			clone := *list
			clone.Anchor = ""
			clone.Content = append([]*yaml.Node(nil), list.Content...)
			replaceGlobalMember(&clone, name)
			setMappingValue(group, key, &clone)
			return
		}
	}
}

func replaceGlobalReference(entry *yaml.Node, key, name string) {
	if entry == nil || entry.Kind != yaml.MappingNode {
		return
	}
	if value := resolveAlias(mappingValue(entry, key)); value != nil && value.Value == globalProxyName {
		setMappingValue(entry, key, globalString(name))
	}
}

func replaceGlobalMember(list *yaml.Node, name string) {
	if list == nil || list.Kind != yaml.SequenceNode {
		return
	}
	for i, entry := range list.Content {
		if resolveAlias(entry).Value == globalProxyName {
			list.Content[i] = globalString(name)
		}
	}
}
